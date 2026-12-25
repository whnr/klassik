import AVFoundation
import Testing

@testable import Klassik
@testable import KlassikEngine

/// The join of two complete files, as a downloaded album plays: the engine places both as file segments. The fixture
/// server supplies the files.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["KLASSIK_SERVER_URL"] != nil))
struct SegmentJoinTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "segments-\(UUID().uuidString)")

    /// The first file starts at a seek that leaves exactly `fileReadSeconds`, the least audio that lets the next file
    /// play as a segment. The second file is longer than the audio that the decoder ever queues, so a full queue
    /// before the first render proves the segment.
    @MainActor
    @Test(
        .timeLimit(.minutes(5)),
        arguments: [("Mendelssohn", "Mendelssohn: Violin Concerto", "mp3"), ("Glide", "Glide in FLAC", "flac")])
    func twoFileSegmentsJoinExactly(search: String, name: String, suffix: String) async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (client, songs) = try await StreamingPlaybackTests.album(search, named: name)
        var files: [URL] = []
        var ranges: [Range<Int64>] = []
        for (index, song) in songs.prefix(2).enumerated() {
            let data = try await StreamingPlaybackTests.bytes(of: song, from: client)
            let url = root.appending(path: "\(index).\(suffix)")
            try data.write(to: url)
            files.append(url)
            let length = try AVAudioFile(forReading: url).length
            if suffix == "mp3" {
                let header = try #require(MP3GaplessInfo.parse(data))
                ranges.append(header.playableRange(decodedLength: length))
            } else {
                ranges.append(0..<length)
            }
        }
        #expect(ranges.map(\.count) == Array(GaplessTests.movementSamples.prefix(2)))
        let rate = GaplessTests.sampleRate
        let lead = Int(GaplessEngine.fileReadSeconds * rate)
        let skipped = ranges[0].count - lead
        let second = ranges[1].count
        #expect(Double(second) / rate > GaplessEngine.aheadSeconds)

        let output = StreamingPlaybackTests.RenderedAudio()
        let events = StreamingPlaybackTests.Events()
        let engine = GaplessEngine(
            rendered: { output.record($0) }, manualRendering: true, gainNode: false, fadeSeconds: 0,
            watchesStarvation: false, renderOnDemand: true)
        defer { engine.discard() }
        engine.onEvent = { event in
            switch event {
            case .failed(let text), .problem(let text): events.log.append("failed \(text)")
            default: break
            }
        }
        let tracks = files.indices.map { PlaybackTrack(id: String($0), duration: 1, suffix: suffix) }
        let local = files
        engine.load(tracks, from: 0, offset: Double(skipped) / rate) { .file(local[Int($0.id)!]) }
        while !engine.hasScheduled(movement: 1), events.log.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(events.log.isEmpty)
        let queued = Int(((engine.decodedSeconds ?? 0) * rate).rounded())
        try #require(queued == lead + second, "The second file must wait as one segment")

        // The silence after the join proves the end of the second file.
        let silence = 4096
        var expected = try Self.samples(of: files[0], ranges[0].upperBound - Int64(lead)..<ranges[0].upperBound)
        expected += try Self.samples(of: files[1], ranges[1])
        expected += [Float](repeating: 0, count: silence)
        let step = 512
        for _ in 0..<(expected.count + Int(rate)) / step {
            try await Self.letTheNodeRead(files[1])
            engine.render(frames: step)
        }
        // The tap delivers whole blocks of a quarter of a second, a moment after the render.
        while output.samples.count < expected.count + Int(rate / 2) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(events.log.isEmpty)

        // The node can start with silence, and a sample of the glide can be zero.
        let heard = Array(output.samples.drop(while: { $0 == 0 }))
        let wanted = Array(expected.drop(while: { $0 == 0 }))
        try #require(heard.count >= wanted.count)
        let errors = zip(heard, wanted).map { abs($0 - $1) }
        let wrong = errors.indices.filter { errors[$0] != 0 }
        // A plain flag keeps thousands of frame numbers out of the log.
        let exact = wrong.isEmpty
        let joinedAt = lead - (expected.count - wanted.count)
        let state = """
            \(wrong.count) wrong frames, \(wrong.first ?? -1)...\(wrong.last ?? -1), join at \(joinedAt), \
            largest error \(errors.max() ?? 0)
            """
        #expect(exact, Comment(rawValue: state))
        // The glide is the source of the files, so this check does not depend on the reference decoder.
        let reference = GaplessTests.movementSamples[0]
        #expect(GaplessTests.alignment(heard, at: joinedAt + 256, referenceAt: reference + 256) == 0)
    }

    private static func samples(of url: URL, _ range: Range<Int64>) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        file.framePosition = range.lowerBound
        let count = AVAudioFrameCount(range.count)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count))
        try file.read(into: buffer, frameCount: count)
        #expect(buffer.frameLength == count)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    /// The node reads its files on its own thread and gives no sign of it. This wait decodes a whole file at a lower
    /// priority, so a slow runner makes the wait longer too. A sleep would not grow with the load.
    private static func letTheNodeRead(_ url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { _ = try GaplessTests.read(AVAudioFile(forReading: url)) })
            }
        }
    }
}
