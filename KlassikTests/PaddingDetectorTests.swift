import Foundation
import Testing

@testable import KlassikEngine

struct PaddingDetectorTests {
    static let rate = 44_100.0
    static let settings = PaddingDetector.Settings()

    /// A 440 Hz tone at about -12 dBFS with room noise at about -70 dBFS under it.
    static func music(_ count: Int, noise: Float = 0.0003, seed: UInt64 = 7) -> [Float] {
        var state = seed
        return (0..<count).map { index in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let random = Float(Int64(bitPattern: state >> 11) % 2001) / 1000 - 1
            // The phase offset keeps both edges of the tone far above the ringing ceiling.
            return Float(0.25 * sin(2 * Double.pi * 440 * Double(index) / 44_100 + 1)) + noise * random
        }
    }

    static func silence(_ count: Int, level: Float = 0) -> [Float] {
        Array(repeating: level, count: count)
    }

    /// Encoder ringing: a decaying burst at the edge of the signal.
    static func ringing(_ count: Int = 24, peak: Float = 0.002) -> [Float] {
        (0..<count).map { peak * pow(0.8, Float($0)) * ($0 % 2 == 0 ? 1 : -1) }
    }

    @Test func findsDigitalSilenceAtTheEnd() {
        let samples = Self.music(20_000) + Self.silence(600)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .padding)
        #expect(scan.paddingSamples == 600)
        // The guard of 1 ms (44 samples) stays on the signal side.
        #expect(scan.cutSamples == 600 - 44)
    }

    @Test func findsDigitalSilenceAtTheStart() {
        let samples = Self.silence(1105) + Self.music(20_000)
        let scan = PaddingDetector.scanHead([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .padding)
        #expect(scan.paddingSamples == 1105)
        #expect(scan.cutSamples == 1105 - 44)
    }

    @Test func countsEncoderRingingAsPadding() {
        let samples = Self.music(20_000) + Self.ringing() + Self.silence(500)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .padding)
        // Ringing below the quiet level counts, so the padding reaches into the burst but not into the tone.
        #expect(scan.paddingSamples >= 500 + 24)
        #expect(scan.paddingSamples <= 500 + 24 + 32)
    }

    @Test func keepsSoundAboveTheQuietLevel() {
        // Sound at -35 dBFS is above the -40 dBFS quiet level, so it is real sound.
        let samples = Self.music(20_000) + Self.silence(600, level: 0.0178)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .none)
        #expect(scan.cutSamples == 0)
    }

    @Test func thresholdDecidesWhatIsQuiet() {
        // -50 dBFS is quiet at the default level and loud at a stricter one.
        let samples = Self.music(20_000) + Self.silence(600, level: 0.00316)
        var strict = Self.settings
        strict.thresholdDB = -60
        let quiet = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(quiet.outcome == .padding)
        let loud = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: strict)
        #expect(loud.outcome == .none)
    }

    @Test func keepsEverythingWhenTheWholeWindowIsSilent() {
        // An intended pause: the scan never meets signal, so it cannot tell padding from a pause.
        let samples = Self.music(20_000) + Self.silence(10_000)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .ambiguous)
        #expect(scan.cutSamples == 0)
    }

    @Test func keepsEverythingWhenTheFileIsSilent() {
        let scan = PaddingDetector.scanHead([Self.silence(500)], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .ambiguous)
        #expect(scan.cutSamples == 0)
    }

    @Test func windowBoundsTheScan() {
        var short = Self.settings
        short.windowMs = 10
        let samples = Self.music(20_000) + Self.silence(600)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: short)
        // 10 ms is 441 samples, all silent: padding reaches past the window.
        #expect(scan.outcome == .ambiguous)
        #expect(scan.cutSamples == 0)
    }

    @Test func findsNothingWhenSignalReachesTheEdge() {
        let samples = Self.music(20_000)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .none)
        #expect(scan.paddingSamples == 0)
        #expect(scan.cutSamples == 0)
    }

    @Test func guardLeavesShortPaddingAlone() {
        let samples = Self.music(20_000) + Self.silence(30)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.paddingSamples == 30)
        #expect(scan.cutSamples == 0)
    }

    @Test func oneLoudChannelKeepsTheFrame() {
        let left = Self.music(20_000) + Self.silence(600)
        let right = Self.music(20_000) + Self.silence(300) + Self.silence(300, level: 0.05)
        let scan = PaddingDetector.scanTail([left, right], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .none)
    }

    @Test func emptyInputKeepsEverything() {
        let scan = PaddingDetector.scanTail([], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .none)
        #expect(scan.cutSamples == 0)
    }

    @Test func boundaryCutsBothSidesOfTwoOpenTracks() {
        let tail = Self.music(20_000) + Self.silence(600)
        let head = Self.silence(1105) + Self.music(20_000)
        let boundary = PaddingDetector.scanBoundary(
            tail: [tail], head: [head], sampleRate: Self.rate, settings: Self.settings,
            gates: (.workaround, .workaround))
        #expect(boundary.tail.cutSamples == 556)
        #expect(boundary.head.cutSamples == 1105 - 44)
        #expect(boundary.cutMilliseconds > 24)
    }

    @Test func boundaryRunsNothingWhenAnyGateSkips() {
        let tail = Self.music(20_000) + Self.silence(600)
        let head = Self.silence(1105) + Self.music(20_000)
        let boundary = PaddingDetector.scanBoundary(
            tail: [tail], head: [head], sampleRate: Self.rate, settings: Self.settings,
            gates: (.workaround, .skip(.encoderHeader)))
        #expect(boundary.tail == .skipped)
        #expect(boundary.head == .skipped)
        #expect(boundary.cutMilliseconds == 0)
    }

    @Test func keepsQuietRunLongerThanTheBound() {
        // The bound is 50 ms, 2205 samples at 44.1 kHz. A longer quiet run may be a pause in the music.
        let samples = Self.music(20_000) + Self.silence(2206)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .none)
        #expect(scan.cutSamples == 0)
    }

    @Test func cutsQuietRunAtTheBound() {
        let samples = Self.music(20_000) + Self.silence(2205)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .padding)
        #expect(scan.cutSamples == 2205 - 44)
    }

    @Test func keepsQuietRunThatEndsInSoftSound() {
        // Sound at -30 dBFS is not loud music. A quiet run next to it is a fade, not a gap.
        let samples = Self.silence(20_000, level: 0.03) + Self.silence(600)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .none)
        #expect(scan.cutSamples == 0)
    }

    @Test func keepsQuietRunWhenLoudMusicStartsAfterTheAdjacency() {
        // The adjacency is 5 ms, 220 samples. Soft sound for 300 samples lies between the run and the music.
        let samples = Self.music(20_000) + Self.silence(300, level: 0.03) + Self.silence(600)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .none)
        #expect(scan.cutSamples == 0)
    }

    @Test func cutsQuietRunWhenLoudMusicStartsWithinTheAdjacency() {
        let samples = Self.music(20_000) + Self.silence(100, level: 0.03) + Self.silence(600)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .padding)
        #expect(scan.paddingSamples == 600)
        #expect(scan.cutSamples == 600 - 44)
    }

    @Test func neverCutsSoundAboveTheQuietLevel() {
        let samples = Self.music(20_000) + Self.ringing() + Self.silence(500)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        let quietest = Float(pow(10, Self.settings.thresholdDB / 20))
        #expect(scan.cutSamples > 0)
        #expect(samples.suffix(scan.cutSamples).allSatisfy { abs($0) <= quietest })
    }

    @Test func cutsDecoderDelayThatFadesInBelowTheQuietLevel() {
        // Encoder and decoder delay: 1105 samples that rise from -90 dBFS to -35 dBFS, then loud music.
        let delay = (0..<1105).map { index -> Float in
            let level = Float(pow(10, (-90 + 55 * Double(index) / 1105) / 20))
            return index.isMultiple(of: 2) ? level : -level
        }
        let samples = delay + Self.music(20_000)
        let scan = PaddingDetector.scanHead([samples], sampleRate: Self.rate, settings: Self.settings)
        #expect(scan.outcome == .padding)
        #expect(abs(scan.paddingSamples - 1005) <= 2)
        #expect(scan.cutSamples == scan.paddingSamples - 44)
    }

    @Test func trimmedRemovesTheCutSamples() {
        let samples = Self.music(1000) + Self.silence(600)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        let trimmed = scan.trimmedTail([samples])
        #expect(trimmed[0].count == samples.count - scan.cutSamples)
        #expect(Array(trimmed[0].prefix(1000)) == Array(samples.prefix(1000)))
    }

    @Test func resultSurvivesStorage() throws {
        let samples = Self.music(20_000) + Self.silence(600)
        let scan = PaddingDetector.scanTail([samples], sampleRate: Self.rate, settings: Self.settings)
        let stored = StoredScan(settings: Self.settings, sampleRate: Self.rate, head: .skipped, tail: scan)
        let again = try JSONDecoder().decode(StoredScan.self, from: JSONEncoder().encode(stored))
        #expect(again == stored)
        #expect(again.matches(settings: Self.settings, sampleRate: Self.rate))
        var other = Self.settings
        other.thresholdDB = -70
        #expect(again.matches(settings: other, sampleRate: Self.rate) == false)
    }
}
