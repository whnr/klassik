import Testing

@testable import KlassikEngine

struct GaplessGateTests {
    static let lame = MP3GaplessInfo(frameCount: 116, samplesPerFrame: 1152, encoderDelay: 576, padding: 755)
    static let smpb = ITunesSMPB(delay: 576, padding: 755, count: 132_301)
    static let m4a = M4AGaplessInfo(priming: 2112, valid: 100_000, total: 103_000)

    @Test func headerlessMP3PassesTheGate() {
        #expect(GaplessGate.evaluate(GaplessGate.Evidence(format: .mp3)) == .workaround)
    }

    @Test func lameHeaderSkipsTheWorkaround() {
        let evidence = GaplessGate.Evidence(format: .mp3, mp3Header: Self.lame)
        #expect(GaplessGate.evaluate(evidence) == .skip(.encoderHeader))
    }

    @Test func xingFrameWithoutCountsPassesTheGate() {
        let empty = MP3GaplessInfo(frameCount: 116, samplesPerFrame: 1152, encoderDelay: 0, padding: 0)
        #expect(GaplessGate.evaluate(GaplessGate.Evidence(format: .mp3, mp3Header: empty)) == .workaround)
    }

    @Test func id3TagSkipsTheWorkaround() {
        let evidence = GaplessGate.Evidence(format: .mp3, iTunesSMPB: Self.smpb)
        #expect(GaplessGate.evaluate(evidence) == .skip(.iTunesSMPB))
    }

    @Test func inconsistentTagPassesTheGate() {
        let bad = ITunesSMPB(delay: 576, padding: 755, count: 0)
        #expect(GaplessGate.evaluate(GaplessGate.Evidence(format: .mp3, iTunesSMPB: bad)) == .workaround)
    }

    @Test func m4aWithTrimDataSkipsTheWorkaround() {
        let evidence = GaplessGate.Evidence(format: .m4a, m4aInfo: Self.m4a)
        #expect(GaplessGate.evaluate(evidence) == .skip(.m4aTrim))
    }

    @Test func losslessSkipsTheWorkaroundWithoutMetadata() {
        #expect(GaplessGate.evaluate(GaplessGate.Evidence(format: .lossless)) == .skip(.lossless))
    }

    @Test func losslessWinsOverAnyMetadata() {
        let evidence = GaplessGate.Evidence(format: .lossless, mp3Header: Self.lame)
        #expect(GaplessGate.evaluate(evidence) == .skip(.lossless))
    }

    @Test func formatFollowsTheSuffix() {
        #expect(GaplessGate.Format(suffix: "MP3") == .mp3)
        #expect(GaplessGate.Format(suffix: "m4a") == .m4a)
        #expect(GaplessGate.Format(suffix: "flac") == .lossless)
        #expect(GaplessGate.Format(suffix: "wav") == .lossless)
        #expect(GaplessGate.Format(suffix: "alac") == .lossless)
        #expect(GaplessGate.Format(suffix: "ogg") == .other)
    }

    @Test func unknownFormatSkipsTheWorkaround() {
        #expect(GaplessGate.evaluate(GaplessGate.Evidence(format: .other)) == .skip(.unsupportedFormat))
    }
}
