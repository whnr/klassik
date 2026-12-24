import Testing

@testable import KlassikEngine

/// Opus and Ogg files fail with a name, not with a general decoder error (sz-u8f4).
@MainActor
struct UnsupportedFormatTests {
    @Test func opusFailsWithItsName() async throws {
        let engine = GaplessEngine(manualRendering: true, watchesStarvation: false)
        var failures: [PlaybackFailure] = []
        engine.onEvent = { event in
            if case .failed(let failure) = event { failures.append(failure) }
        }
        defer { engine.discard() }
        engine.load([PlaybackTrack(id: "o", duration: 1, suffix: "opus")], from: 0, offset: 0) { _ in
            throw CancellationError()
        }
        for _ in 0..<500 where failures.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(failures == [.unsupportedFormat(.opus)])
    }

    @Test func onlyOpusAndOggAreUnsupported() {
        #expect(PlaybackTrack(id: "a", suffix: "OPUS").unsupportedFormat == .opus)
        #expect(PlaybackTrack(id: "a", suffix: "ogg").unsupportedFormat == .ogg)
        #expect(PlaybackTrack(id: "a", suffix: "flac").unsupportedFormat == nil)
        #expect(PlaybackTrack(id: "a").unsupportedFormat == nil)
    }
}
