import AVFoundation

/// Reads the decoded PCM of one track up to its declared frame count. It never converts: the samples keep the
/// rate and channel count of the file (sz-u8f4). Only the system converts, when the output cannot run at that rate.
final class PCMReader: @unchecked Sendable {
    typealias Read = (AVAudioFrameCount) throws -> AVAudioPCMBuffer?

    /// One read of the track.
    enum Output {
        case audio(AVAudioPCMBuffer)
        /// The track ended at its declared frame count.
        case end
    }

    enum Failure: Error, Equatable {
        case format
        case allocation
        case prematureEnd(expected: Int64, actual: Int64)
    }

    let format: AVAudioFormat
    private let source: Read
    /// The declared frames of the track, or nil when the file declares none.
    private let length: Int64?
    private var emitted: Int64 = 0

    init(format: AVAudioFormat, frames: Int64?, read: @escaping Read) {
        self.format = format
        length = frames
        source = read
    }

    /// The next frames of the track, at most `frames`, or nil at its end.
    func read(frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        switch try next(frames: frames) {
        case .audio(let buffer): buffer
        case .end: nil
        }
    }

    func next(frames: AVAudioFrameCount) throws -> Output {
        if let length, emitted >= length {
            try validateRemainingInput()
            return .end
        }
        guard let buffer = try source(frames) else {
            if let length, emitted != length { throw Failure.prematureEnd(expected: length, actual: emitted) }
            return .end
        }
        guard let length, Int64(buffer.frameLength) > length - emitted else {
            emitted += Int64(buffer.frameLength)
            return .audio(buffer)
        }
        buffer.frameLength = AVAudioFrameCount(length - emitted)
        emitted = length
        return .audio(buffer)
    }

    /// The declared length can end before the decoder does. Read on to the decoder's end, so that a source that
    /// breaks off early still fails.
    private func validateRemainingInput() throws {
        while let buffer = try source(4096) {
            guard buffer.frameLength > 0 else { throw Failure.format }
        }
    }
}

/// Decoded PCM of one track, read on the decoder worker.
protocol PCMSource: AnyObject, Sendable {
    var format: AVAudioFormat { get }
    /// The decoded frames that belong to the recording, or nil when the end of the file ends the track.
    var playable: Range<Int64>? { get }
    /// Whether the padding trim may look at this track. Nil when the trim is off or already decided.
    var gate: GaplessGate? { get }
    /// The encoded rate of the latest audio in bits per second, for a source whose bytes still arrive.
    var observedBitrate: Double? { get }
    /// The decoder's place in the file, for a source whose bytes still arrive.
    var consumed: Int64 { get }
    /// Moves to a decoded frame.
    func seek(to frame: Int64) throws
    func read(frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer?
}

/// Reads the playable frames of a complete file on the decoder worker.
final class FilePCMDecoder: PCMSource, @unchecked Sendable {
    let playable: Range<Int64>?
    let gate: GaplessGate? = nil
    let observedBitrate: Double? = nil
    let consumed: Int64 = 0
    var format: AVAudioFormat { file.processingFormat }

    // Only the decoder worker reads the file after `init`, so the class needs no lock.
    private let file: AVAudioFile
    private let end: Int64

    init(_ url: URL, playable: Range<Int64>) throws {
        file = try AVAudioFile(forReading: url)
        self.playable = playable
        end = playable.upperBound
        file.framePosition = playable.lowerBound
    }

    func seek(to frame: Int64) throws { file.framePosition = frame }

    func read(frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        let remaining = end - file.framePosition
        guard remaining > 0 else { return nil }
        let count = AVAudioFrameCount(min(Int64(frames), remaining))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else {
            throw PCMReader.Failure.allocation
        }
        try file.read(into: buffer, frameCount: count)
        guard buffer.frameLength > 0 else {
            throw PCMReader.Failure.prematureEnd(expected: end, actual: file.framePosition)
        }
        return buffer
    }
}
