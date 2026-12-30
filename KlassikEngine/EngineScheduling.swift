import AVFoundation

extension GaplessEngine {
    func schedule(
        from index: Int, offset: Double, file source: @escaping PlaybackFileSource, generation: Int
    ) async {
        // A `discard()` can run between `load` and the start of this task. Then no state may change.
        guard generation == self.generation, !Task.isCancelled else { return }
        buildGraph(generation: generation)
        loadState.decoding = true
        loadState.opener = source
        loadState.firstIndex = index
        watch(generation)
        do {
            var position = index
            while true {
                // After the last track, the load waits for a queue edit.
                while !mayRequest(position, from: index) {
                    if position >= loadState.songs.count { loadState.decoding = false }
                    try await Task.sleep(for: Self.watchInterval)
                    try check(generation)
                }
                loadState.decoding = true
                loadState.requested = position
                let song = loadState.songs[position]
                if let refused = song.unsupportedFormat { throw PlaybackFailure.unsupportedFormat(refused) }
                let seconds = position == index ? offset : 0
                report()
                let track: PlaybackSource
                if let opening = loadState.opening, opening.position == position, opening.id == song.id {
                    self.loadState.opening = nil
                    track = try await opening.task.value
                } else {
                    loadState.opening?.task.cancel()
                    loadState.opening = nil
                    track = try await source(song)
                }
                try check(generation)
                switch track {
                case .file(let url):
                    guard try await scheduleFile(url, position: position, offset: seconds, generation: generation)
                    else {
                        return
                    }
                case .stream(let transfer):
                    guard
                        try await scheduleStream(
                            transfer, song: song, position: position, offset: seconds, generation: generation)
                    else { return }
                }
                onEvent?(.scheduled(position))
                position += 1
            }
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            loadState.opening?.task.cancel()
            loadState.opening = nil
            loadState.decoding = false
            // A successor's failure must not discard the audio before it. Wait for its played-back completion.
            do {
                while loadState.requested > index, (loadState.lastEnded ?? (index - 1)) < loadState.requested - 1 {
                    try check(generation)
                    try await Task.sleep(for: Self.watchInterval)
                }
            } catch { return }
            guard generation == self.generation, !Task.isCancelled else { return }
            // A load that fails leaves no new graph to cross over to, so the parked one must not keep playing.
            retireOutgoing()
            if let failure = failureMapper.serverFailure(for: error) {
                onEvent?(.serverFailed(failure))
            } else {
                onEvent?(.failed(PlaybackFailure(error)))
            }
        }
    }

    /// Only the audible track and its immediate successor may request playback bytes.
    private func mayRequest(_ position: Int, from index: Int) -> Bool {
        loadState.playing && position < loadState.songs.count
            && (position <= index + 1 || audibleMovement() >= position - 1)
    }

    /// Opens the next track while this one still decodes, once this one has filled its lookahead. The open of a
    /// recording can take longer than the audio that waits on the node, and a dry node is a gap in a continuous join.
    /// The same `mayRequest` rule applies, so only the audible track's successor ever opens. `decoded` counts the
    /// frames that the decoder produced and the frames that the arrived bytes still hold: a decoder reads a whole
    /// chunk, so it can wait for bytes that the lookahead does not need yet.
    private func openNext(after position: Int, decoded: Int64, ahead: Int64) {
        let next = position + 1
        guard decoded >= ahead, loadState.opening?.position != next, mayRequest(next, from: loadState.firstIndex),
            let opener = loadState.opener, loadState.songs.indices.contains(next)
        else { return }
        let song = loadState.songs[next]
        loadState.opening = (next, song.id, Task { try await opener(song) })
    }

    /// The frames that the bytes after the decoder's place hold, at the bitrate of the stream.
    private func arrivedFrames(_ transfer: TrackTransfer, rate: Double) -> Int64 {
        guard let stream = loadState.stream, stream.bitrate > 0 else { return 0 }
        return Int64(Double(transfer.bufferedBytes(from: loadState.consumed)) * 8 / stream.bitrate * rate)
    }

    private func audibleMovement() -> Int {
        let sample = playedSamples() ?? 0
        return loadState.timeline.position(at: sample, from: 0)?.movement ?? -1
    }

    func check(_ generation: Int) throws {
        guard generation == self.generation, !Task.isCancelled else { throw CancellationError() }
    }

    private func scheduleFile(_ url: URL, position: Int, offset: Double, generation: Int) async throws -> Bool {
        let file = try AVAudioFile(forReading: url)
        if let info = M4AGaplessInfo.parse(fileAt: url), info.valid > file.length {
            let song = loadState.songs[position]
            let decoder = try await work { try Box(StreamDecoder(fileAt: url)) }.value
            try check(generation)
            loadState.stream = nil
            let original = decoder.playable ?? 0..<file.length
            let proposed = fileRange?(url, original) ?? original
            let playable =
                proposed.lowerBound >= original.lowerBound && proposed.upperBound <= original.upperBound
                    && !proposed.isEmpty
                ? proposed : original
            return try await scheduleDecoded(
                decoder, transfer: nil, song: song, position: position, offset: offset, generation: generation,
                range: playable)
        }
        switch try await connect(file.processingFormat, generation: generation) {
        case .gone: return false
        case .other:
            breakFormat(at: position)
            return false
        case .ready: break
        }
        guard let node = loadState.node else { return false }
        loadState.stream = nil
        let original = Self.playableRange(of: file)
        var proposed = fileRange?(url, original) ?? original
        if fileRange == nil, paddingTrim != nil {
            proposed = await paddingRange(original, url: url, position: position)
            try check(generation)
        }
        let playable =
            proposed.lowerBound >= 0 && proposed.upperBound <= file.length && !proposed.isEmpty
            ? proposed : original
        let range =
            offset > 0 ? Self.seekRange(playable, to: offset, sampleRate: file.processingFormat.sampleRate) : playable
        // The first track of a load waits on a node that does not play yet, so no render can overtake its read.
        if position != loadState.firstIndex, !leavesTimeToRead {
            let song = loadState.songs[position]
            let decoder = try await work { try Box(FilePCMDecoder(url, playable: playable)) }.value
            try check(generation)
            return try await scheduleDecoded(
                decoder, transfer: nil, song: song, position: position, offset: offset, generation: generation)
        }
        // A slow download leaves the player idle; the movement then starts at the current position.
        loadState.timeline.declare(position, frames: Int64(playable.count))
        let skipped = range.lowerBound - playable.lowerBound
        let rendered = playedSamples() ?? 0
        let placed = loadState.timeline.append(
            position, audio: skipped..<(skipped + Int64(range.count)), rendered: rendered)
        loadState.scheduledEnd = placed.upperBound
        // No time, for the reason in `enqueue`.
        node.scheduleSegment(
            file, startingFrame: range.lowerBound, frameCount: AVAudioFrameCount(range.count), at: nil,
            completionCallbackType: completionType, completionHandler: ended(position, generation: generation))
        if loadState.pump != nil { loadState.settle.scheduled(from: placed.lowerBound, at: pumpClock()) }
        try sound()
        return true
    }

    /// Whether the node can read a segment before it has to play it. The node reads on its own thread, and a render
    /// before that read puts silence in place of the first frames. The free-running offline render has no clock, so
    /// no lead gives it time.
    private var leavesTimeToRead: Bool {
        guard !manualRendering || renderOnDemand else { return false }
        return Double(loadState.scheduledEnd - (playedSamples() ?? 0)) / loadState.sampleRate >= Self.fileReadSeconds
    }

    /// Decodes a track while it arrives, and keeps at most `aheadSeconds` of it on the node.
    private func scheduleStream(
        _ transfer: TrackTransfer, song: PlaybackTrack, position: Int, offset: Double, generation: Int
    ) async throws -> Bool {
        loadState.stream = (transfer, AudioBitrate.initial(song))
        loadState.consumed = 0
        loadState.heldFrames = 0
        let flag = loadState.cancelled
        let suffix = song.suffix ?? ""
        let trimsPadding = paddingTrim != nil
        let decoder: StreamDecoder
        do {
            decoder = try await work {
                try Box(StreamDecoder(transfer: transfer, suffix: suffix, cancelled: flag, paddingTrim: trimsPadding))
            }.value
        } catch {
            guard error is StreamDecoder.Failure || (error as? TrackTransfer.Failure) == .requiresCompleteFile else {
                throw error
            }
            // A decoder or metadata range that prevents early playback requires a complete file (ADR 0060).
            let url = try await transfer.finished()
            try check(generation)
            return try await scheduleFile(url, position: position, offset: offset, generation: generation)
        }
        try check(generation)
        return try await scheduleDecoded(
            decoder, transfer: transfer, song: song, position: position, offset: offset, generation: generation)
    }

    private func scheduleDecoded(
        _ decoder: any PCMSource, transfer: TrackTransfer?, song: PlaybackTrack, position: Int, offset: Double,
        generation: Int, range: Range<Int64>? = nil
    ) async throws -> Bool {
        switch try await connect(decoder.format, generation: generation) {
        case .gone: return false
        case .other:
            breakFormat(at: position)
            return false
        case .ready: break
        }
        let sourceRate = decoder.format.sampleRate
        let playable = range ?? decoder.playable ?? 0..<Int64(Double(song.duration ?? 0) * sourceRate)
        let selected = offset > 0 ? Self.seekRange(playable, to: offset, sampleRate: sourceRate) : playable
        let skipped = selected.lowerBound - playable.lowerBound
        if selected.lowerBound > (decoder.playable?.lowerBound ?? 0) {
            _ = try await work { try Box(decoder.seek(to: selected.lowerBound)) }
            try check(generation)
        }
        let rate = loadState.sampleRate
        let expected = (range ?? decoder.playable).map { _ in Int64(selected.count) }
        let reader = PCMReader(format: decoder.format, frames: expected) { try decoder.read(frames: $0) }
        var emitted = skipped
        let origin = emitted
        var fullLength = emitted + (expected ?? Int64(playable.count))
        loadState.timeline.declare(position, frames: fullLength)
        let ahead = Int64((Self.aheadSeconds - Self.chunkSeconds * 2) * rate)
        // A stream has no end to read in advance, so its last window waits off the node until the decoder ends.
        let trims = transfer != nil && paddingTrim != nil && decoder.gate == .workaround
        let window = trims ? PaddingTrim.windowFrames(sourceRate) : 0
        var headWaits = trims && position > loadState.firstIndex
        var held = HeldAudio(reserve: window)
        /// The frame of the track that the next buffer on the node starts with.
        var placed = emitted
        reading: while true {
            let arrived = transfer.map { arrivedFrames($0, rate: rate) } ?? fullLength
            openNext(after: position, decoded: emitted - origin + arrived, ahead: ahead)
            if loadState.scheduledEnd - (playedSamples() ?? 0) >= ahead {
                if let transfer {
                    try startIfReady(transfer, remaining: Double(fullLength - emitted) / rate)
                } else {
                    try sound()
                }
                try await Task.sleep(for: Self.watchInterval)
                try check(generation)
                continue
            }
            let decoded = try await work { try Decoded(decoder, reader: reader) }
            try check(generation)
            if let transfer { loadState.stream = (transfer, AudioBitrate.current(song, observed: decoded.bitrate)) }
            loadState.consumed = decoded.consumed
            switch decoded.output {
            case .audio(let buffer):
                held.append(buffer)
                emitted += Int64(buffer.frameLength)
                if headWaits {
                    // A short read can hold less than the window.
                    guard held.frames >= window else { continue reading }
                    headWaits = false
                    let cut = trimHead(of: &held, position: position, format: decoder.format)
                    emitted -= cut
                    fullLength -= cut
                    loadState.timeline.declare(position, frames: fullLength)
                }
                while let ready = held.release() {
                    enqueue(ready, position: position, audioStart: placed, last: false, generation: generation)
                    placed += Int64(ready.frameLength)
                }
                loadState.heldFrames = AVAudioFrameCount(held.frames)
                if let transfer {
                    try startIfReady(transfer, remaining: Double(fullLength - emitted) / rate)
                } else if placed > origin {
                    try sound()
                }
            case .end:
                guard !held.isEmpty else { throw StreamDecoder.Failure.status(kAudioFileEndOfFileError) }
                if headWaits { _ = trimHead(of: &held, position: position, format: decoder.format) }
                if trims { trimTail(of: &held, position: position, format: decoder.format) }
                let rest = held.drain()
                for (index, buffer) in rest.enumerated() {
                    enqueue(
                        buffer, position: position, audioStart: placed, last: index == rest.count - 1,
                        generation: generation)
                    placed += Int64(buffer.frameLength)
                }
                // The decoder knows the exact length now, also where the file declared none.
                loadState.timeline.declare(position, frames: placed)
                break reading
            }
        }
        loadState.heldFrames = 0
        try sound()
        return true
    }

    /// Hands a buffer to the node without a start time. The node then plays it whole, directly after the audio before
    /// it, or as soon as it can when it ran dry. With a time, a node that already rendered past it drops that part of
    /// the buffer. The render thread runs on between the clock read and the schedule call, so no time read here is safe.
    func enqueue(
        _ buffer: AVAudioPCMBuffer, position: Int, audioStart: Int64, last: Bool, generation: Int
    ) {
        guard let node = loadState.node else { return }
        let rendered = playedSamples() ?? 0
        let placed = loadState.timeline.append(
            position, audio: audioStart..<(audioStart + Int64(buffer.frameLength)), rendered: rendered)
        loadState.scheduledEnd = placed.upperBound
        willSchedule?(position)
        node.scheduleBuffer(
            buffer, at: nil, options: [], completionCallbackType: completionType,
            completionHandler: last ? ended(position, generation: generation) : nil)
        if loadState.pump != nil { loadState.settle.scheduled(from: placed.lowerBound, at: pumpClock()) }
        if loadState.starved, loadState.playing, loadState.pausedAt == nil { endStall() }
    }

    private func ended(
        _ position: Int, generation: Int
    ) -> @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void {
        let deliverCompletion = deliverCompletion
        return { @Sendable [weak self] _ in
            // The engine calls this on its own thread.
            deliverCompletion { [weak self] in self?.finished(position, generation: generation) }
        }
    }

    /// Starts the first sound, or ends a refill, once the start threshold of ADR 0060 is met. Encoded bytes that
    /// arrived but wait undecoded count as buffered audio.
    private func startIfReady(_ transfer: TrackTransfer, remaining: Double) throws {
        guard !loadState.started || loadState.starved, let stream = loadState.stream else { return }
        let decoded = Double(loadState.scheduledEnd - (playedSamples() ?? 0)) / loadState.sampleRate
        let encoded = Double(transfer.bufferedBytes(from: loadState.consumed)) * 8 / stream.bitrate
        // A complete file needs no network estimate.
        let throughput = transfer.snapshot.complete ? Double.infinity : transfer.throughput
        guard decoded >= StartThreshold.minimum || remaining <= 0 else { return report() }
        if let target = StartThreshold.seconds(bitrate: stream.bitrate, throughput: throughput, remaining: remaining),
            decoded + encoded + Double(loadState.heldFrames) / loadState.sampleRate >= target
        {
            try sound()
        } else {
            report()
        }
    }

    private func finished(_ position: Int, generation: Int) {
        guard generation == self.generation, isRunning else { return }
        loadState.lastEnded = position
        onEvent?(.movementEnded(position))
        reportFormatBreak()
    }

    /// Runs decoder work on the worker queue, where its reads may wait for bytes.
    private func work<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        guard let worker = loadState.worker else { throw CancellationError() }
        return try await withCheckedThrowingContinuation { continuation in
            worker.async { continuation.resume(with: Result { try body() }) }
        }
    }

    /// One decoder read: its output, and the decoder's bitrate and place in the file after it.
    private struct Decoded: @unchecked Sendable {
        var output: PCMReader.Output
        var bitrate: Double?
        var consumed: Int64

        init(_ decoder: any PCMSource, reader: PCMReader) throws {
            output = try reader.next(
                frames: AVAudioFrameCount(GaplessEngine.chunkSeconds * reader.format.sampleRate))
            bitrate = decoder.observedBitrate
            consumed = decoder.consumed
        }
    }

    /// The part of a movement that plays after a seek. It keeps at least one frame, so the movement still ends
    /// and the next one follows.
    nonisolated static func seekRange(_ range: Range<Int64>, to seconds: Double, sampleRate: Double) -> Range<Int64> {
        let frame = seconds.isFinite ? Int64((seconds * sampleRate).rounded()) : 0
        let skip = min(max(frame, 0), max(Int64(range.count) - 1, 0))
        return (range.lowerBound + skip)..<range.upperBound
    }

    /// The frames of a decoded file that belong to the recording: the gapless data of an MP3 or an M4A file, else
    /// every frame. The container tells an M4A file, because a stored track may carry no extension.
    nonisolated static func playableRange(of file: AVAudioFile) -> Range<Int64> {
        // A missing header leaves the entire decoded file playable.
        if file.url.pathExtension.lowercased() == "mp3",
            let data = try? Data(contentsOf: file.url, options: .mappedIfSafe),
            let header = MP3GaplessInfo.parse(data)
        {
            return header.playableRange(decodedLength: file.length)
        }
        if let info = M4AGaplessInfo.parse(fileAt: file.url) {
            return info.playableRange(decodedLength: file.length)
        }
        return 0..<file.length
    }
}
