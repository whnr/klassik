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

    @MainActor func testMP3WithoutHeaderDownloadedClosesGaps() async throws {
        try await measure(name: "mp3-bare", suffix: "mp3", streamed: false, closesGaps: true)
    }

    @MainActor func testMP3WithoutHeaderStreamedClosesGaps() async throws {
        try await measure(name: "mp3-bare", suffix: "mp3", streamed: true, closesGaps: true)
    }

    @MainActor func testMP3WithoutHeaderStreamedAfterADownloadClosesGaps() async throws {
        try await measure(name: "mp3-bare", suffix: "mp3", streamed: true, closesGaps: true, downloaded: [0])
    }

    @MainActor func testMP3WithoutHeaderDownloadedAfterAStreamClosesGaps() async throws {
        try await measure(
            name: "mp3-bare", suffix: "mp3", streamed: true, closesGaps: true, downloaded: [1], paced: true)
    }

    @MainActor func testMP3WithoutHeaderStreamedAfterSeekClosesGaps() async throws {
        try await measure(name: "mp3-bare", suffix: "mp3", streamed: true, skipped: 4096, closesGaps: true)
    }

    @MainActor func testMP3StreamedClosesNoGap() async throws {
        try await measure(name: "mp3", suffix: "mp3", streamed: true, closesGaps: true)
    }

    @MainActor func testMP3WithITunSMPBStreamedKeepsEveryFrame() async throws {
        try await measure(name: "mp3-bare", suffix: "mp3", streamed: true, closesGaps: true, tagReadFails: false)
    }

    @MainActor func testMP3WithUnreadableTagStreamedKeepsEveryFrame() async throws {
        try await measure(name: "mp3-bare", suffix: "mp3", streamed: true, closesGaps: true, tagReadFails: true)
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

    /// `downloaded` names the tracks of a streamed pair that play from a complete file. `paced` renders at about nine
    /// times real time: the node reads a file segment on its own thread, and the free-running render can overtake
    /// that read when the file follows a stream, because less than two seconds wait before it.
    @MainActor private func measure(
        name: String, suffix: String, streamed: Bool, skipped: Int = 0, closesGaps: Bool = false,
        downloaded: Set<Int> = [], paced: Bool = false, tagReadFails: Bool? = nil
    ) async throws {
        guard ProcessInfo.processInfo.environment["KLASSIK_GAPLESS_SCOPE"] == "1" else {
            throw XCTSkip("The scope workflow supplies the generated fixtures and HTTP barrier server")
        }
        let base = downloaded.isEmpty ? (streamed ? "streamed" : "downloaded") : "streamed-except-\(downloaded.min()!)"
        let tagPath = tagReadFails.map { $0 ? "-unreadable-tag" : "-smpb" } ?? ""
        let path = base + (closesGaps ? "-closed" : "") + tagPath
        let root = FileManager.default.temporaryDirectory.appending(path: "scope-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = (1...2).map { URL(string: "http://127.0.0.1:8743/scope-\(name)-\($0).\(suffix)")! }
        var files: [Int: URL] = [:]
        var transfers: [Int: TrackTransfer] = [:]
        var uncutFrames: [Int] = []
        for (index, url) in urls.enumerated() {
            if let tagReadFails {
                let (data, response) = try await URLSession.shared.data(from: URL(string: "\(url)?download")!)
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                XCTAssertNil(MP3GaplessInfo.parse(data), "The fixture must have no LAME data")
                let reference = root.appending(path: "reference-\(index).mp3")
                try data.write(to: reference)
                uncutFrames.append(Int(try AVAudioFile(forReading: reference).length))
                transfers[index] = try await taggedStream(
                    data, index: index, root: root, encodedFrames: uncutFrames[index], tagReadFails: tagReadFails)
            } else if streamed, !downloaded.contains(index) {
                let transfer = TrackTransfer(
                    songID: String(index), partial: root.appending(path: "\(index).partial"),
                    target: root.appending(path: "\(index).\(suffix)"), url: url)
                transfers[index] = transfer
                transfer.start()
            } else {
                let (data, response) = try await URLSession.shared.data(from: URL(string: "\(url)?download")!)
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                let file = root.appending(path: "\(index).\(suffix)")
                try data.write(to: file)
                files[index] = file
            }
        }
        let capture = Capture(transfer: transfers[0])
        let engine = GaplessEngine(
            rendered: { capture.record($0) }, manualRendering: true, gainNode: false,
            fadeSeconds: 0, watchesStarvation: false, renderOnDemand: paced)
        var ended = false
        var failure: String?
        engine.onEvent = { event in
            switch event {
            case .movementEnded(1): ended = true
            case .failed(let reason), .problem(let reason): failure = String(describing: reason)
            case .serverFailed(let trouble): failure = String(describing: trouble)
            default: break
            }
        }
        defer {
            engine.discard()
            for transfer in transfers.values { transfer.cancel() }
        }
        let tracks = (0..<2).map {
            PlaybackTrack(
                id: String($0), duration: Int((Double(Self.lengths[$0]) / Self.rate).rounded()), suffix: suffix)
        }
        let sources = transfers
        let local = files
        if closesGaps {
            engine.usePaddingTrim(PaddingTrimHooks(files: { local[Int($0.id)!] }, joins: { _, _ in true }))
        }
        if tagReadFails != nil {
            for transfer in transfers.values { transfer.finish(nil) }
        }
        engine.load(tracks, from: 0, offset: Double(skipped) / Self.rate) { track in
            let index = Int(track.id)!
            if let transfer = sources[index] { return .stream(transfer) }
            return .file(local[index]!)
        }
        let pacer = Task {
            while paced, !Task.isCancelled {
                if engine.hasScheduled(movement: 1) || (engine.decodedSeconds ?? 0) > 0.1 {
                    engine.render(frames: 4096)
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        defer { pacer.cancel() }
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
        pacer.cancel()
        // The node reports a file segment when it has read it, so audio can still wait then.
        while paced, failure == nil, (engine.decodedSeconds ?? 0) > 0 {
            engine.render(frames: 4096)
            try await Task.sleep(for: .milliseconds(10))
        }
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
            "cut_frames": (0..<2).map { [engine.paddingCuts[$0]?.head ?? 0, engine.paddingCuts[$0]?.tail ?? 0] },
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
        if let tagReadFails {
            // Apple's decoder applies a tag that it can read. Without one it keeps the encoder padding.
            let expected = tagReadFails ? uncutFrames : Self.lengths
            for index in 0..<2 {
                XCTAssertEqual(engine.paddingCuts[index] ?? .init(), .init(), "Neither edge may lose frames")
                let duration = try XCTUnwrap(engine.duration(of: index))
                XCTAssertEqual(Int((duration * Self.rate).rounded()), expected[index])
            }
            if tagReadFails {
                XCTAssertEqual(measuredJoin, 2159, "The tag must prevent the estimated cut")
            } else {
                XCTAssertEqual(offsets, [0, 0, 0, 0], "Every source frame must stay in place")
                checkJoin()
            }
        } else if name == "mp3-bare", closesGaps {
            // The guard keeps one quiet millisecond at each edge. The trim has no exact frame count to cut to.
            XCTAssertTrue((0...88).contains(measuredJoin), "The residual gap is \(measuredJoin) frames")
            XCTAssertLessThanOrEqual(silence, 88)
        } else if name == "mp3-bare" {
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

    /// A large picture puts the comment outside retained metadata. Reading audio then discards the comment's bytes.
    /// `encodedFrames` is the decoded length of the same audio without a tag.
    @MainActor private func taggedStream(
        _ data: Data, index: Int, root: URL, encodedFrames: Int, tagReadFails: Bool
    ) async throws -> TrackTransfer {
        let delay = 576  // The encoder delay of libmp3lame.
        let padding = encodedFrames - delay - Self.lengths[index]
        XCTAssertGreaterThanOrEqual(padding, 0)
        // Apple writes fixed-width fields.
        let text = String(format: " 00000000 %08lX %08lX %016lX 00000000 00000000", delay, padding, Self.lengths[index])
        let comment = ITunesSMPBTests.tag(frame: "COMM", body: ITunesSMPBTests.comment(text: text))
        var tag = comment
        if tagReadFails {
            tag = ITunesSMPBTests.tag(frame: "APIC", body: Array(repeating: 7, count: 90_000))
            tag += comment.dropFirst(10)
            tag += Array(repeating: 0, count: 240_000 - tag.count)
            let size = tag.count - 10
            for (index, shift) in [21, 14, 7, 0].enumerated() { tag[6 + index] = UInt8(size >> shift & 0x7F) }
        }
        XCTAssertTrue(try XCTUnwrap(ITunesSMPB.parse(tag: tag)).isConsistent)
        let audio = data.dropFirst(MP3GaplessInfo.id3Size(Array(data.prefix(10))))
        let bytes = Data(tag) + audio
        let capacity: Int64 = 512 * 1024
        XCTAssertLessThanOrEqual(bytes.count, Int(capacity))
        guard bytes.count <= Int(capacity) else { throw TrackTransfer.Failure.storage }
        let transfer = TrackTransfer(
            songID: String(index), partial: root.appending(path: "\(index).partial"),
            target: root.appending(path: "\(index).mp3"), url: nil, capacity: capacity)
        transfer.begin(length: Int64(bytes.count), validator: nil)
        transfer.append(bytes)
        // The engine sends every .stream source to StreamDecoder, including completed transfers.
        let gate = try await Task.detached {
            let decoder = try StreamDecoder(
                transfer: transfer, suffix: "mp3", cancelled: CancelFlag(), paddingTrim: true)
            return decoder.gate
        }.value
        XCTAssertEqual(gate, .skip(tagReadFails ? .unsupportedFormat : .iTunesSMPB))
        if tagReadFails {
            XCTAssertThrowsError(try TrackTransferTests.read(transfer, at: 90_020, count: 10)) { error in
                XCTAssertEqual(error as? TrackTransfer.Failure, .requiresCompleteFile)
            }
        }
        XCTAssertFalse(transfer.hasCompleteFile)
        return transfer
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
