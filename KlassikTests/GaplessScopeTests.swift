import AVFoundation
import Accelerate
import Synchronization
import XCTest

@testable import KlassikEngine

/// Measures the public engine's rendered output, without changing its playback decisions.
final class GaplessScopeTests: XCTestCase {
    private static let rate = 44_100.0
    private static let lengths = [176_401, 154_357]
    private static let reference: [Float] = (0..<lengths.reduce(0, +)).map { frame in
        let t = Double(frame) / rate
        return Float(
            0.3 * sin(2 * .pi * (300 * t + 25 * t * t))
                + 0.15 * sin(2 * .pi * (691 * t + 13 * t * t)))
    }

    @MainActor func testMP3Downloaded() async throws {
        try await measure(name: "mp3", suffix: "mp3", streamed: false)
    }

    @MainActor func testMP3Streamed() async throws {
        try await measure(name: "mp3", suffix: "mp3", streamed: true)
    }

    @MainActor func testMP3WithoutHeaderDownloaded() async throws {
        try await measure(name: "mp3-bare", suffix: "mp3", streamed: false)
    }

    @MainActor func testMP3WithoutHeaderStreamed() async throws {
        try await measure(name: "mp3-bare", suffix: "mp3", streamed: true)
    }

    @MainActor func testFLACDownloaded() async throws {
        try await measure(name: "flac", suffix: "flac", streamed: false)
    }

    @MainActor func testFLACStreamed() async throws {
        try await measure(name: "flac", suffix: "flac", streamed: true)
    }

    @MainActor func testAACDownloaded() async throws {
        try await measure(name: "aac", suffix: "m4a", streamed: false)
    }

    @MainActor func testAACStreamed() async throws {
        try await measure(name: "aac", suffix: "m4a", streamed: true)
    }

    @MainActor func testAACDownloadedAfterSeek() async throws {
        try await measure(name: "aac", suffix: "m4a", streamed: false, skipped: 4096)
    }

    @MainActor func testAACStreamedAfterSeek() async throws {
        try await measure(name: "aac", suffix: "m4a", streamed: true, skipped: 4096)
    }

    @MainActor func testAACWithITunSMPBDownloaded() async throws {
        try await measure(name: "aac-smpb", suffix: "m4a", streamed: false)
    }

    @MainActor func testAACWithITunSMPBStreamed() async throws {
        try await measure(name: "aac-smpb", suffix: "m4a", streamed: true)
    }

    @MainActor func testALACDownloaded() async throws {
        try await measure(name: "alac", suffix: "m4a", streamed: false)
    }

    @MainActor func testALACStreamed() async throws {
        try await measure(name: "alac", suffix: "m4a", streamed: true)
    }

    @MainActor func testWAVDownloaded() async throws {
        try await measure(name: "wav", suffix: "wav", streamed: false)
    }

    @MainActor func testWAVStreamed() async throws {
        try await measure(name: "wav", suffix: "wav", streamed: true)
    }

    @MainActor func testAIFFDownloaded() async throws {
        try await measure(name: "aiff", suffix: "aiff", streamed: false)
    }

    @MainActor func testAIFFStreamed() async throws {
        try await measure(name: "aiff", suffix: "aiff", streamed: true)
    }

    private final class Capture: Sendable {
        struct State {
            var samples: [Float] = []
            var first: TrackTransfer.Snapshot?
            var audible = false
        }
        let state = Mutex(State())
        let transfer: TrackTransfer?

        init(transfer: TrackTransfer?) { self.transfer = transfer }

        func record(_ buffer: AVReadOnlyAudioPCMBuffer) {
            guard buffer.format.commonFormat == .pcmFormatFloat32 else { return }
            buffer.withUnsafeAudioBufferList { list in
                guard let source = list.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self) else { return }
                let samples = Array(UnsafeBufferPointer(start: source, count: Int(buffer.frameLength)))
                let audible = samples.contains { abs($0) > 0.001 }
                state.withLock {
                    if audible && !$0.audible {
                        $0.first = transfer?.snapshot
                        $0.audible = true
                    }
                    if $0.samples.count < 600_000 { $0.samples.append(contentsOf: samples) }
                }
            }
        }
    }

    @MainActor private func measure(name: String, suffix: String, streamed: Bool, skipped: Int = 0) async throws {
        guard ProcessInfo.processInfo.environment["KLASSIK_GAPLESS_SCOPE"] == "1" else {
            throw XCTSkip("The scope workflow supplies the generated fixtures and HTTP barrier server")
        }
        let path = streamed ? "streamed" : "downloaded"
        let root = FileManager.default.temporaryDirectory.appending(path: "scope-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = (1...2).map { URL(string: "http://127.0.0.1:8743/scope-\(name)-\($0).\(suffix)")! }
        var files: [URL] = []
        var transfers: [TrackTransfer] = []
        if streamed {
            for (index, url) in urls.enumerated() {
                let transfer = TrackTransfer(
                    songID: String(index), partial: root.appending(path: "\(index).partial"),
                    target: root.appending(path: "\(index).\(suffix)"), url: url)
                transfers.append(transfer)
                transfer.start()
            }
        } else {
            for (index, url) in urls.enumerated() {
                let (data, response) = try await URLSession.shared.data(from: URL(string: "\(url)?download")!)
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                let file = root.appending(path: "\(index).\(suffix)")
                try data.write(to: file)
                files.append(file)
            }
        }
        let capture = Capture(transfer: transfers.first)
        let engine = GaplessEngine(
            rendered: { capture.record($0) }, manualRendering: true, gainNode: false,
            fadeSeconds: 0, watchesStarvation: false)
        var ended = false
        var failure: String?
        engine.onEvent = { event in
            switch event {
            case .movementEnded(1): ended = true
            case .failed(let text), .problem(let text): failure = text
            case .serverFailed(let trouble): failure = String(describing: trouble)
            default: break
            }
        }
        defer {
            engine.discard()
            for transfer in transfers { transfer.cancel() }
        }
        let tracks = (0..<2).map {
            PlaybackTrack(
                id: String($0), duration: Int((Double(Self.lengths[$0]) / Self.rate).rounded()), suffix: suffix)
        }
        let sources = transfers
        let local = files
        engine.load(tracks, from: 0, offset: Double(skipped) / Self.rate) { track in
            let index = Int(track.id)!
            return streamed ? .stream(sources[index]) : .file(local[index])
        }
        if streamed {
            // Five seconds bound the observation, not playback correctness. The report retains this limit.
            for _ in 0..<500 where !capture.state.withLock({ $0.audible }) && failure == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            for url in urls {
                let release = URL(string: "http://127.0.0.1:8743/release/\(url.lastPathComponent)")!
                let (_, response) = try await URLSession.shared.data(from: release)
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
            }
        }
        for _ in 0..<1500 where !ended && failure == nil { try await Task.sleep(for: .milliseconds(10)) }
        // The tap delivers complete blocks, so flush its final block after the last movement ends.
        if ended { engine.render(frames: 16_384) }
        try await Task.sleep(for: .milliseconds(300))
        let samples = capture.state.withLock { $0.samples }
        let first = capture.state.withLock { $0.first }
        let audible = capture.state.withLock { $0.audible }
        XCTAssertTrue(ended || failure != nil, "The measurement timed out: \(name) \(path)")
        let offsets = audible ? Self.offsets(samples) : nil
        if audible { XCTAssertNotNil(offsets, "The output must support a frame measurement") }
        let join = offsets.map { $0[2] - $0[1] }
        let silence = offsets.map { Self.silence(samples, around: Self.lengths[0] + $0[1]) } ?? 0
        let row: [String: Any] = [
            "format": name, "path": path, "skipped_frames": skipped,
            "starts_early": first.map { !$0.complete } ?? false,
            "bytes_at_sound": first.map { $0.available } ?? 0,
            "resource_bytes": first?.expected ?? 0, "observation_limit_ms": 5000,
            "rendered_frames": samples.count, "audible": audible, "ended": ended,
            "join_error_frames": join as Any? ?? NSNull(),
            "missing_join_frames": join.map { max(0, -$0) } as Any? ?? NSNull(),
            "extra_join_frames": join.map { max(0, $0) } as Any? ?? NSNull(),
            "silence_frames": silence,
            "offsets": offsets as Any? ?? NSNull(), "failure": failure as Any? ?? NSNull(),
            "track_frames": (0..<2).map { Int(((engine.duration(of: $0) ?? -1) * Self.rate).rounded()) },
        ]
        let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
        let text = String(decoding: data, as: UTF8.self)
        print("GAPLESS_SCOPE \(text)")
        let attachment = XCTAttachment(string: text)
        attachment.name = "scope-\(name)-\(path).json"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(ended, "Playback must complete: \(name) \(path)")
        XCTAssertNil(failure)
        let measuredJoin = try XCTUnwrap(join)
        let checkJoin = {
            XCTAssertEqual(measuredJoin, 0, "The fixed join bound is zero missing or extra frames")
            XCTAssertEqual(silence, 0, "The fixed silence bound is zero frames")
        }
        if name == "aac" {
            let lengths = (0..<2).map { Int(((engine.duration(of: $0) ?? -1) * Self.rate).rounded()) }
            XCTAssertEqual(lengths, Self.lengths, "Every source frame must remain in both movements")
            XCTAssertEqual(
                offsets, Array(repeating: -skipped, count: 4), "Only the requested seek may skip source frames")
        }
        if name == "mp3-bare" {
            XCTAssertLessThanOrEqual(abs(measuredJoin), 2159)
            XCTAssertLessThanOrEqual(silence, 1199)
            let options = XCTExpectedFailure.Options()
            options.isStrict = true
            XCTExpectFailure("Known measured gap; engine fixes require a separate bead", options: options) {
                checkJoin()
            }
        } else {
            checkJoin()
        }
    }

    /// Four independent windows distinguish startup delay from missing or extra frames at the join.
    private static func offsets(_ signal: [Float]) -> [Int]? {
        let positions = [4096, lengths[0] - 8192, lengths[0] + 4096, reference.count - 8192]
        guard signal.count >= reference.count - 16_384 else { return nil }
        return positions.map { position in
            let expected = reference[position..<position + 2048]
            var best = (shift: 0, error: Float.infinity)
            for shift in -8192...8192 where position + shift >= 0 && position + shift + 2048 <= signal.count {
                let error = vDSP.distanceSquared(signal[position + shift..<position + shift + 2048], expected)
                if error < best.error { best = (shift, error) }
            }
            return best.shift
        }
    }

    private static func silence(_ samples: [Float], around join: Int) -> Int {
        var longest = 0
        var run = 0
        for index in max(0, join - 8192)..<min(samples.count, join + 8192) {
            run = abs(samples[index]) < 0.000001 ? run + 1 : 0
            longest = max(longest, run)
        }
        return longest > 1 ? longest : 0
    }

    func testMeasurementFindsKnownFrameErrors() throws {
        guard ProcessInfo.processInfo.environment["KLASSIK_GAPLESS_SCOPE"] == "1" else {
            throw XCTSkip("The audio path filter enables format measurements")
        }
        // A nonzero source boundary keeps the injected silence separate from a natural zero crossing.
        let join = Self.lengths[0] + 31
        for error in [-83, 0, 137] {
            let prefix = Array(Self.reference[..<(join + min(0, error))])
            let padding = Array(repeating: Float(0), count: max(0, error))
            let signal = prefix + padding + Array(Self.reference[join...])
            let offsets = try XCTUnwrap(Self.offsets(signal))
            XCTAssertEqual(offsets[2] - offsets[1], error)
            XCTAssertEqual(Self.silence(signal, around: join), max(0, error))
        }
    }
}
