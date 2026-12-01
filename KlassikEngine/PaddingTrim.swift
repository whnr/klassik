import AVFoundation
import Foundation

/// Cuts the padding at the joins of MP3 tracks that carry no gapless data. The app and the Playback Lab share it.
/// It reads the decoded edges of complete files and never writes to a file.
public enum PaddingTrim {
    /// The values that the owner heard in the Playback Lab (sz-wgi8.11).
    public static let settings = PaddingDetector.Settings()

    /// What the trim knows about one complete file.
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

    /// The ranges of adjacent tracks after the cuts. The first edge and the last edge of the list stay.
    public static func ranges(_ inputs: [Input]) -> [Range<Int64>] {
        var ranges = inputs.map(\.range)
        for index in inputs.indices.dropLast() {
            guard case .cut(let end, let start) = boundary(inputs[index], inputs[index + 1]) else { continue }
            let tail = ranges[index]
            let head = ranges[index + 1]
            // A cut never empties a track: a track that short keeps its frames.
            if Int64(end.cutSamples) < tail.count {
                ranges[index] = tail.lowerBound..<(tail.upperBound - Int64(end.cutSamples))
            }
            if Int64(start.cutSamples) < head.count {
                ranges[index + 1] = (head.lowerBound + Int64(start.cutSamples))..<head.upperBound
            }
        }
        return ranges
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
