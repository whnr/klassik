import Testing

@testable import KlassikEngine
@testable import KlassikLab

struct LabPaddingTests {
    private func input(_ gate: GaplessGate = .workaround, ambiguous: Bool = false) -> LabPadding.Input {
        let scan = StoredScan(
            settings: LabPadding.settings, sampleRate: 44100,
            head: .init(outcome: ambiguous ? .ambiguous : .padding, paddingSamples: 200, cutSamples: 156),
            tail: .init(outcome: .padding, paddingSamples: 300, cutSamples: 256))
        return .init(gate: gate, range: 0..<44100, sampleRate: 44100, channels: 2, scan: scan)
    }

    @Test func theExperimentUsesTheMeasuredLevelsAndBounds() {
        #expect(LabPadding.settings.thresholdDB == -40)
        #expect(LabPadding.settings.loudDB == -20)
        #expect(LabPadding.settings.adjacencyMs == 5)
        #expect(LabPadding.settings.boundMs == 50)
        #expect(LabPadding.settings.windowMs == 80)
        #expect(LabPadding.settings.guardMs == 1)
    }

    @Test func onlyInternalEdgesAreCut() {
        let plan = LabPadding.plan([input(), input(), input()])
        #expect(plan.ranges == [0..<43844, 156..<43844, 156..<44100])
        #expect(plan.lines.count == 2)
        #expect(plan.lines[0].contains("padding 500 samples; cut 412 samples"))
    }

    @Test func ambiguousBoundariesKeepBothEdges() {
        let plan = LabPadding.plan([input(), input(ambiguous: true)])
        #expect(plan.ranges == [0..<44100, 0..<44100])
        #expect(plan.lines[0].contains("ambiguous"))
        #expect(plan.lines[0].contains("cut 0 samples"))
    }

    @Test func metadataAndLosslessBoundariesKeepBothEdges() {
        for reason in [GaplessGate.Reason.encoderHeader, .iTunesSMPB, .lossless, .m4aTrim, .unsupportedFormat] {
            let plan = LabPadding.plan([input(), input(.skip(reason))])
            #expect(plan.ranges == [0..<44100, 0..<44100])
            #expect(plan.lines[0].contains(reason.rawValue))
        }
    }

    @Test func aFormatChangeKeepsBothEdges() {
        var next = input()
        next.sampleRate = 48000
        #expect(LabPadding.plan([input(), next]).ranges == [0..<44100, 0..<44100])
        next.sampleRate = 44100
        next.channels = 1
        #expect(LabPadding.plan([input(), next]).ranges == [0..<44100, 0..<44100])
    }
}
