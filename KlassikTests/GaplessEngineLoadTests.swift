import Foundation
import Testing

@testable import Klassik
@testable import KlassikEngine

@Suite(.serialized)
@MainActor
struct GaplessEngineLoadTests {
    @MainActor private final class Recorder {
        var events: [PlaybackEngineEvent] = []
        var fileRequests = 0
    }

    /// A load starts its task on the main actor. A `discard()` before that task runs must leave the engine silent.
    @Test func aLoadThatADiscardReplacedSendsNothing() async throws {
        let recorder = Recorder()
        let engine = GaplessEngine()
        engine.onEvent = { recorder.events.append($0) }
        let song = Song(id: "a-0", title: "Movement 1", duration: 10, suffix: "wav")
        engine.load([song.playbackTrack], from: 0, offset: 0) { _ in
            recorder.fileRequests += 1
            throw CancellationError()
        }
        engine.discard()
        try await Task.sleep(for: .milliseconds(200))
        #expect(recorder.events.isEmpty)
        #expect(recorder.fileRequests == 0)
        #expect(!engine.isRunning)
    }
    @Test func resumeBeforeGraphCreationRetainsPlaybackIntent() async throws {
        let recorder = Recorder()
        let engine = GaplessEngine()
        let song = Song(id: "a-0", title: "Movement 1", duration: 10, suffix: "wav")
        engine.load([song.playbackTrack], from: 0, offset: 0) { _ in
            recorder.fileRequests += 1
            throw CancellationError()
        }
        engine.pause()
        try engine.resume()
        defer { engine.discard() }
        try await Task.sleep(for: .milliseconds(200))
        #expect(recorder.fileRequests == 1)
    }

    /// iOS shows an app with a running output as playing, and then sends the next headphone press as Pause. A Pause
    /// before the first sound comes while the session activates or the decoder format is not yet known.
    @Test func aGraphThatConnectsDuringAPauseKeepsItsOutputStoppedUntilAResume() async throws {
        let files = NativeRateTests()
        let file = try files.wav("paused.wav", rate: 48_000, channels: 2, count: 4_800)
        defer { try? FileManager.default.removeItem(at: files.root) }
        let recorder = Recorder()
        let engine = GaplessEngine(manualRendering: true, fadeSeconds: 0, watchesStarvation: false)
        engine.onEvent = { recorder.events.append($0) }
        defer { engine.discard() }
        // A paused load requests no track, so the Pause comes while the requested track opens.
        engine.load([PlaybackTrack(id: "0", duration: 1, suffix: "wav")], from: 0, offset: 0) { _ in
            engine.pause()
            return .file(file)
        }
        for _ in 0..<300 where engine.sourceSampleRate == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(engine.sourceSampleRate == 48_000)
        #expect(!engine.outputRuns)
        #expect(engine.isRunning)
        try engine.resume()
        func ended() -> Bool { recorder.events.contains { if case .movementEnded(0) = $0 { true } else { false } } }
        for _ in 0..<300 where !ended() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(ended())
    }
}
