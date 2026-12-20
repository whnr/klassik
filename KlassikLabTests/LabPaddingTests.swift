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
        #expect(
            plan.lines[0]
                == "Boundary 1 → 2: gate pass; end of file 1: padding 300 samples; cut 256 samples; "
                + "start of file 2: padding 200 samples; cut 156 samples")
        #expect(
            plan.lines[1]
                == "Boundary 2 → 3: gate pass; end of file 2: padding 300 samples; cut 256 samples; "
                + "start of file 3: padding 200 samples; cut 156 samples")
    }

    @Test func anUncutEdgeKeepsItsOwnZeroInTheLog() {
        var outgoing = input()
        outgoing.scan?.tail = .init(outcome: .none, paddingSamples: 0, cutSamples: 0)
        let headOnly = LabPadding.plan([outgoing, input()])
        #expect(headOnly.ranges == [0..<44100, 156..<44100])
        #expect(headOnly.lines[0].contains("end of file 1: padding 0 samples; cut 0 samples"))
        #expect(headOnly.lines[0].contains("start of file 2: padding 200 samples; cut 156 samples"))

        var incoming = input()
        incoming.scan?.head = .init(outcome: .none, paddingSamples: 0, cutSamples: 0)
        let tailOnly = LabPadding.plan([input(), incoming])
        #expect(tailOnly.ranges == [0..<43844, 0..<44100])
        #expect(tailOnly.lines[0].contains("end of file 1: padding 300 samples; cut 256 samples"))
        #expect(tailOnly.lines[0].contains("start of file 2: padding 0 samples; cut 0 samples"))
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

    @Test func aStreamedCaseShowsTheCutsOfTheEngine() {
        #expect(
            LabPadding.streamedLines(count: 2, cuts: [0: .init(tail: 1500), 1: .init(head: 500)])
                == ["Boundary 1 → 2: streamed; end of file 1: cut 1500 samples; start of file 2: cut 500 samples"])
        #expect(
            LabPadding.streamedLines(count: 2, cuts: [:])
                == ["Boundary 1 → 2: streamed; end of file 1: cut 0 samples; start of file 2: cut 0 samples"])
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
