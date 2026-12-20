import AVFoundation
import AudioToolbox

/// Decodes a track while its bytes arrive (ADR 0060). The system decoder reads through callbacks; each callback
/// waits on the decoder's worker queue for missing bytes. Call every method on that one queue.
final class StreamDecoder: PCMSource, @unchecked Sendable {
    enum Failure: Error, Equatable {
        /// The format has not passed the early-start gate, so the track must be complete first.
        case unsupported
        /// The server sent no length; the callbacks cannot report the file size.
        case unknownLength
        case allocation
        case status(OSStatus)
        case prematureEnd(expected: Int64, actual: Int64)
    }

    /// Formats that decode while their bytes arrive. MP3 and FLAC passed the gate of ADR 0060 on iOS 27
    /// (EarlyPlaybackTests). M4A (AAC and ALAC), WAV and AIFF read through the same callbacks; an M4A file with its
    /// moov box last needs one range request for that box (`Header.m4a`).
    static let earlyFormats: Set<String> = ["mp3", "flac", "m4a", "wav", "aiff", "aif"]
    /// Each wait for bytes ends with an error after this time, so that a dead connection does not hang playback.
    static let readTimeout = Duration.seconds(30)

    static func canStartEarly(_ song: PlaybackTrack) -> Bool {
        earlyFormats.contains(song.suffix?.lowercased() ?? "")
    }

    /// The decoded format: the same standard format that AVAudioFile gives a complete file.
    let format: AVAudioFormat
    /// The decoded frames that belong to the recording, when the file declares them: MP3 without encoder delay and
    /// padding, FLAC from STREAMINFO, M4A from its gapless data, WAV and AIFF from their header. Nil means that the
    /// end of the file ends the track.
    let playable: Range<Int64>?
    /// Whether the padding trim may look at this track. Nil when the trim is off.
    let gate: GaplessGate?
    var sampleRate: Double { format.sampleRate }
    /// The end of the latest read: the decoder's place in the file. Arrived bytes after it are buffered audio.
    var consumed: Int64 { context.consumed }

    private let context: Context
    private let file: AudioFileID
    private let decoder: ExtAudioFileRef
    /// The decoded frame that the next read returns.
    private var cursor: Int64 = 0
    /// Bytes the decoder consumed against the frames it returned, for the bitrate estimate.
    private var history: [(frames: Int64, bytes: Int64)] = []

    /// Opens the decoder. It waits for the response head of `transfer`, then for the bytes that the format needs.
    convenience init(
        transfer: TrackTransfer, suffix: String, cancelled: CancelFlag, paddingTrim: Bool = false
    ) throws {
        let suffix = suffix.lowercased()
        guard Self.earlyFormats.contains(suffix) else { throw Failure.unsupported }
        let length = try transfer.length(timeout: Self.readTimeout, isCancelled: { cancelled.isSet })
        guard let length else { throw Failure.unknownLength }
        let context = Context(transfer: transfer, length: length, cancelled: cancelled)
        try self.init(context: context, suffix: suffix, paddingTrim: paddingTrim)
    }

    /// Complete AAC files need the same trim override as streams when the system rounds their edit-list duration.
    convenience init(fileAt url: URL) throws {
        try self.init(context: Context(fileAt: url), suffix: "m4a")
    }

    private init(context: Context, suffix: String, paddingTrim: Bool = false) throws {
        let header = try Self.header(suffix: suffix, context: context)
        let gate = paddingTrim ? Self.gate(suffix: suffix, header: header, context: context) : nil
        var opened: AudioFileID?
        let type = Self.fileType(suffix)
        let status = AudioFileOpenWithCallbacks(
            Unmanaged.passUnretained(context).toOpaque(),
            { context, position, requested, destination, actual in
                Unmanaged<Context>.fromOpaque(context).takeUnretainedValue()
                    .read(position: position, requested: requested, into: destination, actual: actual)
            }, nil,
            { context in
                Unmanaged<Context>.fromOpaque(context).takeUnretainedValue().length
            }, nil, type, &opened)
        guard status == noErr, let opened else { throw Self.error(context, status) }
        var wrapped: ExtAudioFileRef?
        let wrap = ExtAudioFileWrapAudioFileID(opened, false, &wrapped)
        guard wrap == noErr, let wrapped else {
            AudioFileClose(opened)
            throw Failure.status(wrap)
        }
        var source = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var result = ExtAudioFileGetProperty(wrapped, kExtAudioFileProperty_FileDataFormat, &size, &source)
        guard result == noErr,
            let format = AVAudioFormat(
                standardFormatWithSampleRate: source.mSampleRate, channels: source.mChannelsPerFrame)
        else {
            ExtAudioFileDispose(wrapped)
            AudioFileClose(opened)
            throw Failure.status(result)
        }
        let restored: Bool
        do {
            restored = try Self.restoreAACFrames(header, file: opened, decoder: wrapped, source: source)
        } catch {
            ExtAudioFileDispose(wrapped)
            AudioFileClose(opened)
            throw error
        }
        var client = format.streamDescription.pointee
        result = ExtAudioFileSetProperty(
            wrapped, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &client)
        guard result == noErr else {
            ExtAudioFileDispose(wrapped)
            AudioFileClose(opened)
            throw Failure.status(result)
        }
        self.context = context
        self.file = opened
        self.decoder = wrapped
        self.format = format
        self.gate = gate
        if restored, case .m4a(let info?, _)? = header {
            self.playable = 0..<info.valid
        } else {
            self.playable = header?.playable(decodedLength: Self.length(of: wrapped))
        }
    }

    /// The movie timescale can round an AAC ending down. Override decoder trimming with exact sample-table timing.
    private static func restoreAACFrames(
        _ header: Header?, file: AudioFileID, decoder: ExtAudioFileRef, source: AudioStreamBasicDescription
    ) throws -> Bool {
        guard source.mFormatID == kAudioFormatMPEG4AAC,
            case .m4a(let info?, _)? = header,
            let decoded = length(of: decoder), decoded < info.valid
        else { return false }
        var packets: UInt64 = 0
        var size = UInt32(MemoryLayout<UInt64>.size)
        let status = AudioFileGetProperty(file, kAudioFilePropertyAudioDataPacketCount, &size, &packets)
        guard status == noErr else { throw Failure.status(status) }
        let (total, overflow) = packets.multipliedReportingOverflow(by: UInt64(source.mFramesPerPacket))
        guard !overflow, total <= UInt64(Int64.max), info.priming >= 0,
            info.priming <= Int64(Int32.max), info.valid <= Int64(total) - info.priming
        else { throw PCMReader.Failure.format }
        let remainder = Int64(total) - info.priming - info.valid
        guard remainder <= Int64(Int32.max) else { throw PCMReader.Failure.format }
        // Extended Audio File Services uses only priming and remainder when this property is set.
        var table = AudioFilePacketTableInfo(
            mNumberValidFrames: 0, mPrimingFrames: Int32(info.priming), mRemainderFrames: Int32(remainder))
        let result = ExtAudioFileSetProperty(
            decoder, kExtAudioFileProperty_PacketTable, UInt32(MemoryLayout<AudioFilePacketTableInfo>.size), &table)
        guard result == noErr else { throw Failure.status(result) }
        return true
    }

    deinit {
        ExtAudioFileDispose(decoder)
        AudioFileClose(file)
    }

    /// Moves to a decoded frame, as AVAudioFile's frame position does for a complete file.
    func seek(to frame: Int64) throws {
        let status = ExtAudioFileSeek(decoder, frame)
        guard status == noErr else { throw Self.error(context, status) }
        cursor = frame
        history = []
    }

    /// The next decoded frames of the recording, at most `frames`, or nil at its end. Encoder delay and padding
    /// never leave the decoder.
    func read(frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        while true {
            let end = playable?.upperBound ?? .max
            guard cursor < end else { return nil }
            let wanted = AVAudioFrameCount(min(Int64(frames), end - cursor))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: wanted) else {
                throw Failure.allocation
            }
            // ExtAudioFileRead takes the byte sizes in the buffer list as the space it may fill.
            buffer.frameLength = buffer.frameCapacity
            var count = UInt32(wanted)
            let status = ExtAudioFileRead(decoder, &count, buffer.mutableAudioBufferList)
            guard status == noErr else { throw Self.error(context, status) }
            guard count > 0 else {
                if let playable, cursor < playable.upperBound {
                    throw Failure.prematureEnd(expected: playable.upperBound, actual: cursor)
                }
                return nil
            }
            buffer.frameLength = count
            let start = cursor
            cursor += Int64(count)
            record()
            // The frames before the recording are encoder delay.
            let first = max(playable?.lowerBound ?? 0, start)
            if first >= cursor { continue }
            return first == start ? buffer : Self.slice(buffer, from: AVAudioFrameCount(first - start))
        }
    }

    /// The encoded rate over the latest two decoded seconds, in bits per second.
    var observedBitrate: Double? {
        guard let last = history.last,
            let first = history.first(where: { Double(last.frames - $0.frames) <= 2 * sampleRate }),
            last.frames > first.frames
        else { return nil }
        return Double(last.bytes - first.bytes) * 8 / (Double(last.frames - first.frames) / sampleRate)
    }

    /// A failed read explains a decoder error better than the decoder's own status.
    private static func error(_ context: Context, _ status: OSStatus) -> any Error {
        if let failure = context.failure { return failure }
        return Failure.status(status)
    }

    private func record() {
        history.append((cursor, context.consumed))
        history.removeAll { Double(cursor - $0.frames) > 2 * sampleRate }
    }

    static func slice(_ buffer: AVAudioPCMBuffer, from offset: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        let count = buffer.frameLength - offset
        guard let part = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: count),
            let source = buffer.floatChannelData, let target = part.floatChannelData
        else { return nil }
        part.frameLength = count
        for channel in 0..<Int(buffer.format.channelCount) {
            target[channel].update(from: source[channel].advanced(by: Int(offset)), count: Int(count))
        }
        return part
    }

    /// The header that declares the frames of the recording. The decoder must never learn the end of a track
    /// from missing bytes.
    private enum Header {
        case mp3(MP3GaplessInfo)
        case flac(totalSamples: Int64)
        /// An M4A file, with the gapless data of its moov box when it has any, and the frames its packets declare.
        case m4a(M4AGaplessInfo?, declared: Int64?)
        /// A file whose header counts its frames: WAV and AIFF.
        case counted

        /// The decoded frames that belong to the recording. `decodedLength` is the decoder's own frame count, which
        /// AVAudioFile also reports for a complete file, so both paths cut the same frames.
        func playable(decodedLength: Int64?) -> Range<Int64>? {
            switch self {
            case .mp3(let info):
                // Without a count, assume a decoder that removes only its own delay: that length exceeds the recording.
                return info.playableRange(
                    decodedLength: decodedLength ?? Int64(info.frameCount * info.samplesPerFrame))
            case .flac(let totalSamples):
                return 0..<totalSamples
            case .m4a(let info, let declared):
                // The complete-file path cuts by the same rule, so both paths keep one timeline.
                guard let decodedLength else { return nil }
                if let info { return info.playableRange(decodedLength: decodedLength) }
                return 0..<min(decodedLength, declared ?? decodedLength)
            case .counted:
                return decodedLength.map { 0..<$0 }
            }
        }
    }

    /// Reads the header before the decoder opens, while a bounded window still holds the first bytes.
    private static func header(suffix: String, context: Context) throws -> Header? {
        switch suffix {
        case "mp3":
            let head = try context.bytes(at: 0, count: 10)
            let tag = MP3GaplessInfo.id3Size(head)
            let frames = try context.bytes(at: Int64(tag), count: MP3GaplessInfo.headerSearch)
            return MP3GaplessInfo.parse(afterTag: frames).map(Header.mp3)
        case "flac":
            let head = try context.bytes(at: 0, count: 42)
            return FLACStreamInfo.parse(head).map { Header.flac(totalSamples: $0.totalSamples) }
        case "m4a":
            let body = try M4AGaplessInfo.moovBody(length: context.length) { offset, count in
                try context.bytes(at: offset, count: count)
            }
            let info = body.flatMap { M4AGaplessInfo.parse(moov: $0) }
            return .m4a(info, declared: body.flatMap { M4AGaplessInfo.declaredFrames(moov: $0) })
        default:
            return .counted
        }
    }

    /// The same evidence that the trim of a complete file reads. A tag that cannot be read keeps every frame.
    private static func gate(suffix: String, header: Header?, context: Context) -> GaplessGate {
        let format = GaplessGate.Format(suffix: suffix)
        guard format == .mp3 else { return .skip(format == .lossless ? .lossless : .unsupportedFormat) }
        var evidence = GaplessGate.Evidence(format: format)
        if case .mp3(let info)? = header { evidence.mp3Header = info }
        guard GaplessGate.evaluate(evidence) == .workaround else { return GaplessGate.evaluate(evidence) }
        do {
            let tag = MP3GaplessInfo.id3Size(try context.bytes(at: 0, count: 10))
            evidence.iTunesSMPB = try ITunesSMPB.parse(tagLength: tag) {
                try context.bytes(at: Int64($0), count: $1)
            }
        } catch {
            return .skip(.unsupportedFormat)
        }
        return GaplessGate.evaluate(evidence)
    }

    private static func fileType(_ suffix: String) -> AudioFileTypeID {
        switch suffix {
        case "flac": kAudioFileFLACType
        case "m4a": kAudioFileM4AType
        case "wav": kAudioFileWAVEType
        case "aiff", "aif": kAudioFileAIFFType
        default: kAudioFileMP3Type
        }
    }

    /// The decoder's frame count. iOS applies the MP3 gapless header to some files and then reports only the
    /// recording; for others it reports every decoded frame.
    private static func length(of decoder: ExtAudioFileRef) -> Int64? {
        var frames: Int64 = 0
        var size = UInt32(MemoryLayout<Int64>.size)
        let status = ExtAudioFileGetProperty(decoder, kExtAudioFileProperty_FileLengthFrames, &size, &frames)
        return status == noErr && frames > 0 ? frames : nil
    }

    /// What the callbacks share with the decoder. Only the worker queue touches it.
    private final class Context {
        let transfer: TrackTransfer?
        let handle: FileHandle?
        let length: Int64
        let cancelled: CancelFlag
        /// The end of the latest read. The decoder reads its audio in order, so a tail metadata read is soon replaced.
        var consumed: Int64 = 0
        var failure: (any Error)?

        init(transfer: TrackTransfer, length: Int64, cancelled: CancelFlag) {
            self.transfer = transfer
            self.handle = nil
            self.length = length
            self.cancelled = cancelled
        }

        init(fileAt url: URL) throws {
            let handle = try FileHandle(forReadingFrom: url)
            self.handle = handle
            self.transfer = nil
            self.length = Int64(try handle.seekToEnd())
            self.cancelled = CancelFlag()
        }

        deinit { try? handle?.close() }

        func read(
            position: Int64, requested: UInt32, into destination: UnsafeMutableRawPointer,
            actual: UnsafeMutablePointer<UInt32>
        ) -> OSStatus {
            guard position >= 0 else { return kAudioFilePositionError }
            do {
                let count: Int
                if let transfer {
                    count = try transfer.read(
                        at: position, count: Int(requested), into: destination, timeout: StreamDecoder.readTimeout,
                        isCancelled: { cancelled.isSet })
                } else if let handle {
                    try handle.seek(toOffset: UInt64(position))
                    let data = try handle.read(upToCount: Int(requested)) ?? Data()
                    data.copyBytes(to: destination.assumingMemoryBound(to: UInt8.self), count: data.count)
                    count = data.count
                } else {
                    throw PCMReader.Failure.format
                }
                actual.pointee = UInt32(count)
                consumed = position + Int64(count)
                return noErr
            } catch {
                failure = error
                actual.pointee = 0
                // An error, not the end of the file: missing bytes must never end a track.
                return kAudioFileUnspecifiedError
            }
        }

        func bytes(at position: Int64, count: Int) throws -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: count)
            var actual: UInt32 = 0
            let status = bytes.withUnsafeMutableBytes { buffer in
                read(position: position, requested: UInt32(count), into: buffer.baseAddress!, actual: &actual)
            }
            guard status == noErr else { throw failure ?? Failure.status(status) }
            return Array(bytes.prefix(Int(actual)))
        }
    }
}

extension StreamDecoder.Failure: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .unsupported, .unknownLength, .status: "This iPhone could not decode the track."
        case .allocation: "This iPhone cannot allocate an audio buffer."
        case .prematureEnd: "The track ended before its declared length."
        }
    }
}

/// The STREAMINFO block at the start of a native FLAC file.
struct FLACStreamInfo: Equatable, Sendable {
    var sampleRate: Int
    var channels: Int
    var bitsPerSample: Int
    var totalSamples: Int64

    /// `bytes` start at the file's "fLaC" marker. A zero sample count means that the encoder did not know it.
    static func parse(_ bytes: [UInt8]) -> FLACStreamInfo? {
        guard bytes.count >= 26, bytes[0..<4] == [0x66, 0x4C, 0x61, 0x43], bytes[4] & 0x7F == 0 else { return nil }
        let packed = bytes[18..<26].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let info = FLACStreamInfo(
            sampleRate: Int(packed >> 44), channels: Int(packed >> 41 & 0x7) + 1,
            bitsPerSample: Int(packed >> 36 & 0x1F) + 1, totalSamples: Int64(packed & 0xF_FFFF_FFFF))
        return info.totalSamples > 0 ? info : nil
    }
}

/// A flag that one thread sets and another reads.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() { lock.withLock { value = true } }
}
