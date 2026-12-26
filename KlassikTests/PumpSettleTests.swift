import AVFoundation
import Testing

@testable import KlassikEngine

/// The test pump leaves scheduled audio on the node for a short time before it renders it.
@Suite(.serialized)
@MainActor
struct PumpSettleTests {
    @MainActor private final class Clock {
        var now = ContinuousClock.now
    }

    @MainActor private final class Recorder {
        var scheduled = false
    }

    @Test func aRenderStopsBeforeNewAudio() {
        let now = ContinuousClock.now
        var settle = PumpSettle()
        settle.scheduled(from: 1_000, at: now)
        let before = settle.allows(1_000, at: now)
        let into = settle.allows(1_001, at: now)
        #expect(before)
        #expect(!into)
    }

    @Test func eachBufferWaitsForItsOwnTime() {
        let now = ContinuousClock.now
        let later = now + .milliseconds(4)
        var settle = PumpSettle()
        settle.scheduled(from: 0, at: now)
        settle.scheduled(from: 1_000, at: later)
        let early = settle.allows(1_000, at: later)
        let first = settle.allows(1_000, at: now + PumpSettle.time)
        let both = settle.allows(2_000, at: now + PumpSettle.time)
        let last = settle.allows(2_000, at: later + PumpSettle.time)
        #expect(!early)
        #expect(first)
        #expect(!both)
        #expect(last)
    }

    /// The clock stands still until the test moves it, so runner load cannot change the result.
    @Test func thePumpRendersOnlyWhenTheTimeHasPassed() async throws {
        let files = NativeRateTests()
        // A folder that stays behind is harmless: its name is unique, and it lies in the temporary directory.
        defer { try? FileManager.default.removeItem(at: files.root) }
        let file = try files.wav("settle.wav", rate: 48_000, channels: 2, count: 4_800)
        let clock = Clock()
        let recorder = Recorder()
        let engine = GaplessEngine(
            manualRendering: true, fadeSeconds: 0, watchesStarvation: false, pumpClock: { clock.now })
        defer { engine.discard() }
        engine.onEvent = { if case .scheduled(0) = $0 { recorder.scheduled = true } }
        engine.load([PlaybackTrack(id: "0", duration: 1, suffix: "wav")], from: 0, offset: 0) { _ in .file(file) }
        for _ in 0..<500 where !recorder.scheduled { try await Task.sleep(for: .milliseconds(10)) }
        try #require(recorder.scheduled)
        try await Task.sleep(for: .milliseconds(100))
        #expect(engine.isSounding)
        #expect(engine.decodedSeconds == 0.1)
        clock.now += PumpSettle.time
        for _ in 0..<500 where engine.decodedSeconds != 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(engine.decodedSeconds == 0)
    }

    private struct FakeTime: RenderTime {
        var isSampleTimeValid = false
        var isHostTimeValid = false
        var sampleTime: Int64 = 0
    }

    /// The conversion of a time without a sample time and a host time ends the process, so it must not start.
    @Test func aTimeWithoutAValidValueIsNeverConverted() {
        var conversions = 0
        let position = convertedSampleTime(of: FakeTime(sampleTime: 7)) { _ in
            conversions += 1
            return FakeTime(isSampleTimeValid: true, sampleTime: 480)
        }
        #expect(position == nil)
        #expect(conversions == 0)
    }

    @Test(arguments: [(true, false), (false, true), (true, true)])
    func aTimeWithOneValidValueGivesTheConvertedSample(sample: Bool, host: Bool) {
        let time = FakeTime(isSampleTimeValid: sample, isHostTimeValid: host, sampleTime: 7)
        let position = convertedSampleTime(of: time) { _ in FakeTime(isSampleTimeValid: true, sampleTime: 480) }
        #expect(position == 480)
    }

    @Test func anUnavailableSampleGivesNoPosition() {
        let time = FakeTime(isSampleTimeValid: true, isHostTimeValid: true, sampleTime: 7)
        let unusable = convertedSampleTime(of: time) { _ in FakeTime(isHostTimeValid: true, sampleTime: 480) }
        let missing = convertedSampleTime(of: time) { _ in nil }
        #expect(unusable == nil)
        #expect(missing == nil)
    }

    /// The real node goes through the same check.
    @Test func aNodeWithoutARenderTimeHasNoPosition() throws {
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        engine.attach(node)
        try engine.connectNode(node, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1_024)
        try engine.start()
        defer { engine.stop() }
        let position = node.playedSampleTime
        #expect(position == nil)
    }
}
