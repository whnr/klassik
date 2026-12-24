import AVFoundation
import Foundation
import Testing

@testable import KlassikEngine

/// The trim of MP3 padding at the joins, through the engine seam that the Playback Lab uses. The generated PCM has
/// 200 silent frames at the start and 300 at the end, so the cuts are 156 and 256 frames after the 1 ms guard.
@Suite(.serialized)
@MainActor
struct PaddingTrimTests {
    private static let rate = 44100.0

    private func file() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "trim-\(UUID().uuidString).wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100))
        buffer.frameLength = 44100
        let channels = try #require(buffer.floatChannelData)
        for channel in 0..<2 {
            for frame in 0..<44100 {
                channels[channel][frame] = frame < 200 || frame >= 43800 ? 0 : 0.25
            }
        }
        let output = try AVAudioFile(forWriting: url, settings: format.settings)
        try output.write(from: buffer)
        return url
    }

    private func input(_ gate: GaplessGate = .workaround, head: PaddingDetector.EdgeScan.Outcome = .padding)
        -> PaddingTrim.Input
    {
        let scan = StoredScan(
            settings: PaddingTrim.settings, sampleRate: Self.rate,
            head: .init(outcome: head, paddingSamples: 200, cutSamples: head == .padding ? 156 : 0),
            tail: .init(outcome: .padding, paddingSamples: 300, cutSamples: 256))
        return .init(gate: gate, range: 0..<44100, sampleRate: Self.rate, channels: 2, scan: scan)
    }

    /// Plays the two files and returns the lengths that the engine scheduled, in frames. `onDevice` tells which
    /// tracks have a complete file; nil turns the trim off. `joins` tells which joins the trim may cut; by default
    /// only the join from "a" to "b".
    private func play(
        suffix: String = "mp3", onDevice: ((String) -> Bool)?,
        joins: @escaping (String, String) -> Bool = { $0 == "a" && $1 == "b" }
    ) async throws -> (first: Int64, second: Int64) {
        let first = try file()
        let second = try file()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let original = try Data(contentsOf: first)
        let engine = GaplessEngine(manualRendering: true, watchesStarvation: false, renderOnDemand: true)
        defer { engine.discard() }
        if let onDevice {
            engine.usePaddingTrim(
                PaddingTrimHooks(
                    files: { track in onDevice(track.id) ? (track.id == "a" ? first : second) : nil },
                    joins: { joins($0.id, $1.id) }))
        }
        var failure: PlaybackFailure?
        engine.onEvent = { if case .failed(let reason) = $0 { failure = reason } }
        let tracks = [PlaybackTrack(id: "a", suffix: suffix), PlaybackTrack(id: "b", suffix: suffix)]
        engine.load(tracks, from: 0, offset: 0) { .file($0.id == "a" ? first : second) }
        for _ in 0..<200 where !engine.hasScheduled(movement: 1) && failure == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(failure == nil)
        #expect(engine.hasScheduled(movement: 1))
        #expect(try Data(contentsOf: first) == original)
        let lengths = try (#require(engine.duration(of: 0)), #require(engine.duration(of: 1)))
        return (Int64((lengths.0 * Self.rate).rounded()), Int64((lengths.1 * Self.rate).rounded()))
    }

    @Test func theAppUsesTheSettingsThatTheOwnerHeardInTheLab() {
        #expect(PaddingTrim.settings.thresholdDB == -40)
        #expect(PaddingTrim.settings.loudDB == -20)
        #expect(PaddingTrim.settings.adjacencyMs == 5)
        #expect(PaddingTrim.settings.boundMs == 50)
        #expect(PaddingTrim.settings.windowMs == 80)
        #expect(PaddingTrim.settings.guardMs == 1)
    }

    @Test func onlyTheInnerEdgesOfAJoinAreCut() {
        #expect(PaddingTrim.ranges([input(), input(), input()]) == [0..<43844, 156..<43844, 156..<44100])
    }

    @Test func anAmbiguousEdgeKeepsBothEdgesOfItsJoin() {
        #expect(PaddingTrim.boundary(input(), input(head: .ambiguous)) == .ambiguous)
        #expect(PaddingTrim.ranges([input(), input(head: .ambiguous)]) == [0..<44100, 0..<44100])
    }

    @Test func tracksWithGaplessDataOrLosslessFormatsKeepBothEdges() {
        for reason in [GaplessGate.Reason.encoderHeader, .iTunesSMPB, .lossless, .m4aTrim, .unsupportedFormat] {
            #expect(PaddingTrim.ranges([input(), input(.skip(reason))]) == [0..<44100, 0..<44100])
            #expect(PaddingTrim.ranges([input(.skip(reason)), input()]) == [0..<44100, 0..<44100])
        }
    }

    @Test func aMissingScanOrAFormatChangeKeepsBothEdges() {
        var next = input()
        next.scan = nil
        #expect(PaddingTrim.boundary(input(), next) == .unavailable)
        next = input()
        next.sampleRate = 48000
        #expect(PaddingTrim.boundary(input(), next) == .unavailable)
        next = input()
        next.channels = 1
        #expect(PaddingTrim.boundary(input(), next) == .unavailable)
    }

    @Test func theInspectionReadsTheEdgesAndLeavesTheFileAlone() throws {
        let url = try file()
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try Data(contentsOf: url)
        let input = try PaddingTrim.inspect(url, suffix: "mp3")
        #expect(input.gate == .workaround)
        #expect(input.scan?.head.cutSamples == 156)
        #expect(input.scan?.tail.cutSamples == 256)
        #expect(try PaddingTrim.inspect(url, suffix: "flac").scan == nil)
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func theEngineCutsBothEdgesOfAJoinOfFilesOnTheDevice() async throws {
        let lengths = try await play(onDevice: { _ in true })
        #expect(lengths.first == 44100 - 256)
        #expect(lengths.second == 44100 - 156)
    }

    @Test func theEngineKeepsBothEdgesOfAJoinThatTheHostRefuses() async throws {
        let lengths = try await play(onDevice: { _ in true }, joins: { _, _ in false })
        #expect(lengths.first == 44100)
        #expect(lengths.second == 44100)
    }

    @Test func theEngineWithoutTheTrimPlaysEveryFrame() async throws {
        let lengths = try await play(onDevice: nil)
        #expect(lengths.first == 44100)
        #expect(lengths.second == 44100)
    }

    @Test func theEngineKeepsTheEdgesOfLosslessTracks() async throws {
        let lengths = try await play(suffix: "wav", onDevice: { _ in true })
        #expect(lengths.first == 44100)
        #expect(lengths.second == 44100)
    }

    /// Loads "a", "b" and "c" from "a" and returns once "b" is scheduled. The engine asks for "c" only when "b" is
    /// audible, and nothing renders here, so a queue edit can still replace it. The trim may cut the join from "b"
    /// to "c" only. `whileScanning` runs when the trim asks for the file of "c".
    private func scheduleTwoOfThree(
        joins: Bool = true, whileScanning: @escaping @MainActor (GaplessEngine) -> Void = { _ in }
    ) async throws -> (engine: GaplessEngine, files: [URL]) {
        let files = try [file(), file(), file()]
        let urls = Dictionary(uniqueKeysWithValues: zip(["a", "b", "c"], files))
        let engine = GaplessEngine(manualRendering: true, watchesStarvation: false, renderOnDemand: true)
        engine.usePaddingTrim(
            PaddingTrimHooks(
                files: { [weak engine] track in
                    if track.id == "c", let engine { whileScanning(engine) }
                    return urls[track.id]
                },
                joins: { joins && $0.id == "b" && $1.id == "c" }))
        var failure: PlaybackFailure?
        engine.onEvent = { if case .failed(let reason) = $0 { failure = reason } }
        engine.load(tracks("a", "b", "c"), from: 0, offset: 0) { .file(urls[$0.id] ?? files[0]) }
        for _ in 0..<200 where !engine.hasScheduled(movement: 1) && failure == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(failure == nil)
        #expect(engine.hasScheduled(movement: 1))
        return (engine, files)
    }

    private func tracks(_ ids: String...) -> [PlaybackTrack] {
        ids.map { PlaybackTrack(id: $0, suffix: "mp3") }
    }

    private func cleanUp(_ engine: GaplessEngine, _ files: [URL]) {
        engine.discard()
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    /// A cut tail suits only the track that it was cut for, so the host must load again to replace that track.
    @Test func theEngineRefusesToReplaceTheTrackThatATailWasCutFor() async throws {
        let (engine, files) = try await scheduleTwoOfThree()
        defer { cleanUp(engine, files) }
        #expect(!engine.replace(tracks("a", "b", "x")))
        #expect(!engine.replace(tracks("a", "b")))
        #expect(engine.replace(tracks("a", "b", "c", "x")))
    }

    @Test func theEngineReplacesTheNextTrackAfterAWholeTail() async throws {
        let (engine, files) = try await scheduleTwoOfThree(joins: false)
        defer { cleanUp(engine, files) }
        #expect(engine.replace(tracks("a", "b", "x")))
    }

    @Test func theEngineKeepsATailWhoseNextTrackChangesDuringTheScan() async throws {
        var accepted: Bool?
        let (engine, files) = try await scheduleTwoOfThree { engine in
            accepted = engine.replace(tracks("a", "b", "x"))
        }
        defer { cleanUp(engine, files) }
        #expect(accepted == true)
        let length = try #require(engine.duration(of: 1))
        #expect(Int64((length * Self.rate).rounded()) == 44100)
    }

    /// A track without a complete file on the device streams. The other track then cuts its own edge of the join.
    @Test(arguments: ["a", "b", ""]) func theEngineCutsTheEdgeNextToATrackThatStreams(onDevice: String) async throws {
        let lengths = try await play(onDevice: { $0 == onDevice })
        #expect(lengths.first == 44100 - 256)
        #expect(lengths.second == 44100 - 156)
    }

    @Test func aTailBeforeAStreamIsDecidedAlone() {
        #expect(PaddingTrim.cuts(input(), after: .none, before: .streamed) == .init(tail: 256))
        #expect(PaddingTrim.cuts(input(.skip(.encoderHeader)), after: .none, before: .streamed) == .init())
        #expect(PaddingTrim.cuts(input(), after: .none, before: .none) == .init())
    }

    @Test func aHeadFollowsTheTrackBeforeIt() {
        #expect(PaddingTrim.cuts(input(), after: .known(input()), before: .none) == .init(head: 156))
        #expect(PaddingTrim.cuts(input(), after: .known(input(.skip(.encoderHeader))), before: .none) == .init())
        var ambiguous = input()
        ambiguous.scan?.tail = .init(outcome: .ambiguous, paddingSamples: 0, cutSamples: 0)
        #expect(PaddingTrim.cuts(input(), after: .known(ambiguous), before: .none) == .init())
    }

    @Test func aCutNeverEmptiesATrack() {
        var short = input()
        short.range = 0..<200
        #expect(PaddingTrim.cuts(short, after: .known(input()), before: .streamed) == .init(head: 156))
    }
}
