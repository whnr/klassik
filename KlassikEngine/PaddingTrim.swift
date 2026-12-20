import AVFoundation
import Foundation

/// Cuts the padding at the joins of MP3 tracks that carry no gapless data. The app and the Playback Lab share it.
/// It reads the decoded edges of a complete file or of a stream, and never writes to a file.
public enum PaddingTrim {
    /// The values that the owner heard in the Playback Lab (sz-wgi8.11).
    public static let settings = PaddingDetector.Settings()

    /// What the trim knows about one complete file, or about the decoded edges of a stream.
    public struct Input: Sendable {
        public var gate: GaplessGate
        /// The frames that play without the trim.
        public var range: Range<Int64>
        public var sampleRate: Double
        public var channels: Int
        /// Nil when the gate skips the track.
        public var scan: StoredScan?

        public init(gate: GaplessGate, range: Range<Int64>, sampleRate: Double, channels: Int, scan: StoredScan?) {
            self.gate = gate
            self.range = range
            self.sampleRate = sampleRate
            self.channels = channels
            self.scan = scan
        }
    }

    /// What the trim does at the join of two tracks.
    public enum Boundary: Equatable, Sendable {
        /// The gate skips one of the two tracks.
        case gate(tail: GaplessGate, head: GaplessGate)
        /// A scan is missing, or the two tracks differ in sample rate or channels.
        case unavailable
        /// One edge cannot tell padding from a pause, so both edges stay.
        case ambiguous
        case cut(tail: PaddingDetector.EdgeScan, head: PaddingDetector.EdgeScan)
    }

    public static func boundary(_ tail: Input, _ head: Input) -> Boundary {
        guard tail.gate == .workaround, head.gate == .workaround else { return .gate(tail: tail.gate, head: head.gate) }
        guard tail.sampleRate == head.sampleRate, tail.channels == head.channels,
            let end = tail.scan?.tail, let start = head.scan?.head
        else { return .unavailable }
        guard end.outcome != .ambiguous, start.outcome != .ambiguous else { return .ambiguous }
        return .cut(tail: end, head: start)
    }

    /// What plays next to one edge of a track.
    public enum Neighbour: Sendable {
        /// No track that belongs to the same music, or one that the trim knows nothing about.
        case none
        /// An MP3 that is still to arrive. Its own edge is unknown when this track needs its decision.
        case streamed
        case known(Input)
    }

    /// The frames that the trim removes from the two edges of one track.
    public struct Cuts: Equatable, Sendable {
        public var head: Int64 = 0
        public var tail: Int64 = 0

        public init(head: Int64 = 0, tail: Int64 = 0) {
            self.head = head
            self.tail = tail
        }
    }

    /// The cuts of one track between its neighbours. A join with a stream has no second edge to compare when the
    /// first track ends, so that tail is decided alone. Every cut frame is quiet there too.
    public static func cuts(_ own: Input, after previous: Neighbour, before next: Neighbour) -> Cuts {
        var cuts = Cuts()
        if case .known(let tail) = previous, case .cut(_, let start) = boundary(tail, own) {
            cuts.head = Int64(start.cutSamples)
        }
        switch next {
        case .none: break
        case .streamed:
            if own.gate == .workaround, let end = own.scan?.tail { cuts.tail = Int64(end.cutSamples) }
        case .known(let head):
            if case .cut(let end, _) = boundary(own, head) { cuts.tail = Int64(end.cutSamples) }
        }
        // A cut never empties a track: a track that short keeps its frames.
        if cuts.tail >= own.range.count { cuts.tail = 0 }
        if cuts.head >= Int64(own.range.count) - cuts.tail { cuts.head = 0 }
        return cuts
    }

    /// The frames at one edge that a scan needs.
    static func windowFrames(_ sampleRate: Double) -> Int { Int((settings.windowMs / 1000 * sampleRate).rounded()) }

    /// The ranges of adjacent tracks after the cuts. The first edge and the last edge of the list stay.
    public static func ranges(_ inputs: [Input]) -> [Range<Int64>] {
        inputs.indices.map { index in
            let own = inputs[index]
            let cuts = Self.cuts(
                own, after: index > 0 ? .known(inputs[index - 1]) : .none,
                before: index + 1 < inputs.count ? .known(inputs[index + 1]) : .none)
            return (own.range.lowerBound + cuts.head)..<(own.range.upperBound - cuts.tail)
        }
    }

    /// Reads the gapless data and the two edge windows of a complete file, at its native sample rate.
    public static func inspect(_ url: URL, suffix: String, settings: PaddingDetector.Settings = settings) throws
        -> Input
    {
        let file = try AVAudioFile(forReading: url)
        let format = GaplessGate.Format(suffix: suffix)
        var evidence = GaplessGate.Evidence(format: format)
        var range = 0..<file.length
        if format == .mp3 {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            evidence.mp3Header = MP3GaplessInfo.parse(data)
            evidence.iTunesSMPB = MP3GaplessInfo.iTunesSMPB(in: data)
            if let header = evidence.mp3Header, header.encoderDelay > 0 || header.padding > 0 {
                range = header.playableRange(decodedLength: file.length)
            } else if let tag = evidence.iTunesSMPB {
                range = tag.playableRange(decodedLength: file.length)
            }
        }
        // Only MP3 files without gapless data take part. Other formats keep their engine path.
        let gate = format == .m4a ? GaplessGate.skip(.unsupportedFormat) : GaplessGate.evaluate(evidence)
        let rate = file.processingFormat.sampleRate
        var result = Input(
            gate: gate, range: range, sampleRate: rate, channels: Int(file.processingFormat.channelCount), scan: nil)
        guard gate == .workaround else { return result }
        let count = min(file.length, Int64((settings.windowMs / 1000 * rate).rounded()))
        guard count > 0 else { return result }
        let head = try samples(file, at: 0, count: AVAudioFrameCount(count))
        let tail = try samples(file, at: file.length - count, count: AVAudioFrameCount(count))
        result.scan = StoredScan(
            settings: settings, sampleRate: rate,
            head: PaddingDetector.scanHead(head, sampleRate: rate, settings: settings),
            tail: PaddingDetector.scanTail(tail, sampleRate: rate, settings: settings))
        return result
    }

    private static func samples(_ file: AVAudioFile, at offset: Int64, count: AVAudioFrameCount) throws -> [[Float]] {
        file.framePosition = offset
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else {
            throw CocoaError(.fileReadUnknown)
        }
        try file.read(into: buffer, frameCount: count)
        guard buffer.frameLength == count, let channels = buffer.floatChannelData else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return (0..<Int(buffer.format.channelCount)).map {
            Array(UnsafeBufferPointer(start: channels[$0], count: Int(buffer.frameLength)))
        }
    }
}
