import AVFoundation

extension GaplessEngine {
    /// The track after `position` when its join may lose padding.
    private func joinedSuccessor(of position: Int) -> PlaybackTrack? {
        guard let hooks = paddingTrim, loadState.songs.indices.contains(position),
            loadState.songs.indices.contains(position + 1),
            hooks.joins(loadState.songs[position], loadState.songs[position + 1])
        else { return nil }
        return loadState.songs[position + 1]
    }

    /// A successor that still arrives. Only an MP3 can join one that the trim cuts.
    private func streamedNeighbour(_ track: PlaybackTrack?) -> PaddingTrim.Neighbour {
        track.map { GaplessGate.Format(suffix: $0.suffix ?? "") == .mp3 } == true ? .streamed : .none
    }

    /// The edges of the track before `position`, when this load read them and the host joins the two tracks.
    private func playedNeighbour(of position: Int) -> PaddingTrim.Neighbour {
        guard position > 0, joinedSuccessor(of: position - 1) != nil, let edge = loadState.edges[position - 1] else {
            return .none
        }
        return .known(edge)
    }

    /// Reads the edges of a complete file once, or returns nil when it cannot be read.
    private func inspect(_ file: URL, _ track: PlaybackTrack) async -> PaddingTrim.Input? {
        if let known = paddingInputs[file] { return known }
        let suffix = track.suffix ?? file.pathExtension
        // Not on the decoder's worker queue: a stream read there may wait for bytes.
        let scan = Task.detached { try PaddingTrim.inspect(file, suffix: suffix) }
        // A file that cannot be scanned plays without a padding cut.
        guard let input = try? await scan.value else { return nil }
        paddingInputs[file] = input
        return input
    }

    /// The range of the file at `position` without the padding at its joins. A neighbour that the host does not join
    /// takes no part, so the edge next to it stays. A file that cannot be read keeps every frame.
    func paddingRange(_ original: Range<Int64>, url: URL, position: Int) async -> Range<Int64> {
        guard let hooks = paddingTrim, loadState.songs.indices.contains(position) else { return original }
        let current = loadState.songs[position]
        var previous = playedNeighbour(of: position)
        if position > 0, joinedSuccessor(of: position - 1) != nil,
            let file = hooks.files(loadState.songs[position - 1])
        {
            guard let input = await inspect(file, loadState.songs[position - 1]), !Task.isCancelled else {
                return original
            }
            previous = .known(input)
        }
        // Read once: the check after the scans compares the queue with the track that the cut was decided for.
        let successor = loadState.songs.indices.contains(position + 1) ? loadState.songs[position + 1] : nil
        var next = streamedNeighbour(joinedSuccessor(of: position))
        if let joined = joinedSuccessor(of: position), let file = hooks.files(joined) {
            guard let input = await inspect(file, joined), !Task.isCancelled else { return original }
            next = .known(input)
        }
        // A file without a join to cut plays as with the trim off, so it is not read.
        if case .none = previous, case .none = next { return original }
        guard let own = await inspect(url, current), !Task.isCancelled else { return original }
        let cuts = PaddingTrim.cuts(own, after: previous, before: next)
        let lower = original.lowerBound + cuts.head
        let upper = original.upperBound - cuts.tail
        guard lower < upper else { return original }
        if cuts.tail > 0 {
            // A queue edit can replace the next track during the scans. The tail then needs a new decision.
            guard loadState.songs.indices.contains(position + 1),
                loadState.songs[position + 1].id == successor?.id
            else {
                return await paddingRange(original, url: url, position: position)
            }
            loadState.cutTail = position
        }
        loadState.edges[position] = own
        loadState.paddingCuts[position] = cuts
        return lower..<upper
    }

    /// Cuts the start of a stream that follows on a joined track. It returns the frames that it removed.
    func trimHead(of held: inout HeldAudio, position: Int, format: AVAudioFormat) -> Int64 {
        let scan = PaddingDetector.scanHead(
            held.head(PaddingTrim.windowFrames(format.sampleRate)), sampleRate: format.sampleRate,
            settings: PaddingTrim.settings)
        let own = Self.edge(head: scan, frames: held.frames, format: format)
        let before = held.frames
        held.cutHead(Int(PaddingTrim.cuts(own, after: playedNeighbour(of: position), before: .none).head))
        let cut = Int64(before - held.frames)
        loadState.paddingCuts[position, default: .init()].head = cut
        return cut
    }

    /// Cuts the end of a stream, when all of it is decoded, and keeps the scan for the track after it.
    func trimTail(of held: inout HeldAudio, position: Int, format: AVAudioFormat) {
        let scan = PaddingDetector.scanTail(
            held.tail(PaddingTrim.windowFrames(format.sampleRate)), sampleRate: format.sampleRate,
            settings: PaddingTrim.settings)
        let own = Self.edge(tail: scan, frames: held.frames, format: format)
        loadState.edges[position] = own
        let next = streamedNeighbour(joinedSuccessor(of: position))
        let cut = PaddingTrim.cuts(own, after: .none, before: next).tail
        held.cutTail(Int(cut))
        loadState.paddingCuts[position, default: .init()].tail = cut
        if cut > 0 { loadState.cutTail = position }
    }

    private static func edge(
        head: PaddingDetector.EdgeScan = .skipped, tail: PaddingDetector.EdgeScan = .skipped, frames: Int,
        format: AVAudioFormat
    ) -> PaddingTrim.Input {
        PaddingTrim.Input(
            gate: .workaround, range: 0..<Int64(frames), sampleRate: format.sampleRate,
            channels: Int(format.channelCount),
            scan: StoredScan(settings: PaddingTrim.settings, sampleRate: format.sampleRate, head: head, tail: tail))
    }
}
