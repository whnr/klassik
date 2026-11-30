import Foundation

/// Finds the padding at the edges of a decoded lossy track that carries no gapless data. The padding is a quiet run
/// at the edge, where the encoder and decoder delay and the end padding lie. A quiet run counts only when loud music
/// starts right next to it, and it is shorter than the bound. Every sample it cuts is quiet, so no sound is cut.
/// When it cannot tell padding from an intended pause, it keeps everything.
public enum PaddingDetector {
    public struct Settings: Equatable, Sendable, Codable {
        /// A sample at or below this level is quiet. Encoder ringing and the decoder delay lie below it, and
        /// music lies above it in the measured MP3 without a header.
        public var thresholdDB: Double = -40
        /// A sample above this level is loud music. A quiet run must meet loud music within `adjacencyMs`.
        public var loudDB: Double = -20
        /// How far past the quiet run the loud music must start.
        public var adjacencyMs: Double = 5
        /// The longest quiet run that counts as padding. The encoder and decoder delay is 1105 samples, 25 ms at
        /// 44.1 kHz. A longer quiet run is a pause in the music.
        public var boundMs: Double = 50
        /// How far from the edge the scan looks. It must be longer than the bound and the adjacency.
        public var windowMs: Double = 80
        /// Silence that stays on the signal side of the cut.
        public var guardMs: Double = 1
        /// A shorter run of silence is no padding: a zero crossing of real music is that short.
        public var minimumSilenceSamples: Int = 16

        public init() {}
    }

    /// The result for one edge of one track.
    public struct EdgeScan: Equatable, Sendable, Codable {
        public enum Outcome: String, Equatable, Sendable, Codable {
            /// The gate skipped the track; nothing was scanned.
            case skipped
            /// No padding at this edge: no quiet run, a run past the bound, or no loud music next to it.
            case none
            /// Padding found; `cutSamples` may still be zero when the padding is shorter than the guard.
            case padding
            /// Silence fills the window, so padding cannot be told from a pause. Nothing is cut.
            case ambiguous
        }

        public var outcome: Outcome
        /// The quiet run from the edge inward.
        public var paddingSamples: Int
        /// The samples to remove from the edge: the padding less the guard.
        public var cutSamples: Int

        public static let skipped = EdgeScan(outcome: .skipped, paddingSamples: 0, cutSamples: 0)

        /// The tail of every channel without the cut.
        public func trimmedTail(_ channels: [[Float]]) -> [[Float]] {
            channels.map { Array($0.dropLast(cutSamples)) }
        }

        /// The head of every channel without the cut.
        public func trimmedHead(_ channels: [[Float]]) -> [[Float]] {
            channels.map { Array($0.dropFirst(cutSamples)) }
        }
    }

    /// Both edges of one join: the end of one track and the start of the next.
    public struct BoundaryScan: Equatable, Sendable {
        public var tail: EdgeScan
        public var head: EdgeScan
        public var sampleRate: Double

        public init(tail: EdgeScan, head: EdgeScan, sampleRate: Double) {
            self.tail = tail
            self.head = head
            self.sampleRate = sampleRate
        }

        /// What the cut removes from the gap at this join.
        public var cutMilliseconds: Double {
            sampleRate > 0 ? Double(tail.cutSamples + head.cutSamples) / sampleRate * 1000 : 0
        }
    }

    /// Scans the last samples of a track.
    public static func scanTail(_ channels: [[Float]], sampleRate: Double, settings: Settings) -> EdgeScan {
        scan(channels, sampleRate: sampleRate, settings: settings, fromEnd: true)
    }

    /// Scans the first samples of a track.
    public static func scanHead(_ channels: [[Float]], sampleRate: Double, settings: Settings) -> EdgeScan {
        scan(channels, sampleRate: sampleRate, settings: settings, fromEnd: false)
    }

    /// Scans the end of one track and the start of the next. A track whose gate skips it is not scanned, and its
    /// edge stays whole, so the join stays as the existing path plays it.
    public static func scanBoundary(
        tail: [[Float]], head: [[Float]], sampleRate: Double, settings: Settings,
        gates: (tail: GaplessGate, head: GaplessGate)
    ) -> BoundaryScan {
        guard gates.tail == .workaround, gates.head == .workaround else {
            return BoundaryScan(tail: .skipped, head: .skipped, sampleRate: sampleRate)
        }
        return BoundaryScan(
            tail: scanTail(tail, sampleRate: sampleRate, settings: settings),
            head: scanHead(head, sampleRate: sampleRate, settings: settings), sampleRate: sampleRate)
    }

    private static func scan(
        _ channels: [[Float]], sampleRate: Double, settings: Settings, fromEnd: Bool
    ) -> EdgeScan {
        guard let length = channels.map(\.count).min(), length > 0, sampleRate > 0 else {
            return EdgeScan(outcome: .none, paddingSamples: 0, cutSamples: 0)
        }
        let window = min(length, max(1, Int((settings.windowMs / 1000 * sampleRate).rounded())))
        let quiet = Float(pow(10, settings.thresholdDB / 20))
        let loud = Float(pow(10, settings.loudDB / 20))
        let bound = Int((settings.boundMs / 1000 * sampleRate).rounded())
        let adjacency = Int((settings.adjacencyMs / 1000 * sampleRate).rounded())

        // The loudest channel decides, so that a sound on one channel is never cut.
        func level(_ step: Int) -> Float {
            let index = fromEnd ? length - 1 - step : step
            return channels.reduce(Float(0)) { max($0, abs($1[index])) }
        }

        var run = 0
        while run < window, level(run) <= quiet { run += 1 }
        if run == window { return EdgeScan(outcome: .ambiguous, paddingSamples: 0, cutSamples: 0) }
        guard run >= settings.minimumSilenceSamples, run <= bound else {
            return EdgeScan(outcome: .none, paddingSamples: 0, cutSamples: 0)
        }
        // Quiet that ends in soft sound is a fade, not a gap. Only loud music next to the run makes it padding.
        let next = run..<min(window, run + adjacency + 1)
        guard next.contains(where: { level($0) > loud }) else {
            return EdgeScan(outcome: .none, paddingSamples: 0, cutSamples: 0)
        }
        let guardSamples = Int((settings.guardMs / 1000 * sampleRate).rounded())
        return EdgeScan(outcome: .padding, paddingSamples: run, cutSamples: max(0, run - guardSamples))
    }
}

/// The scan of one track, kept next to its cached file so that the scan runs once. It is valid only for the
/// settings and the sample rate that made it.
public struct StoredScan: Equatable, Sendable, Codable {
    public var settings: PaddingDetector.Settings
    public var sampleRate: Double
    public var head: PaddingDetector.EdgeScan
    public var tail: PaddingDetector.EdgeScan

    public init(
        settings: PaddingDetector.Settings, sampleRate: Double, head: PaddingDetector.EdgeScan,
        tail: PaddingDetector.EdgeScan
    ) {
        self.settings = settings
        self.sampleRate = sampleRate
        self.head = head
        self.tail = tail
    }

    public func matches(settings: PaddingDetector.Settings, sampleRate: Double) -> Bool {
        self.settings == settings && self.sampleRate == sampleRate
    }
}
