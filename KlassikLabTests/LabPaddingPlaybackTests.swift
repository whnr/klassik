import AVFoundation
import KlassikEngine
import Testing

@testable import KlassikLab

struct LabPaddingPlaybackTests {
    private func file() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "padding-\(UUID().uuidString).wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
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

    @Test func nativeWindowsReachTheDetectorWithoutChangingTheFile() throws {
        let url = try file()
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try Data(contentsOf: url)
        // The generated PCM isolates the file-reader seam from encoder-dependent padding.
        let input = try LabPadding.inspect(url, suffix: "mp3")
        #expect(input.scan?.head.paddingSamples == 200)
        #expect(input.scan?.head.cutSamples == 156)
        #expect(input.scan?.tail.paddingSamples == 300)
        #expect(input.scan?.tail.cutSamples == 256)
        #expect(try Data(contentsOf: url) == original)
        let lossless = try LabPadding.inspect(url, suffix: "wav")
        #expect(lossless.gate == .skip(.lossless))
        #expect(lossless.scan == nil)
    }

    @Test func encodedMP3KeepsEncoderPrimingSeparateFromDecoderDelay() throws {
        let bundle = Bundle(for: FixtureBundle.self)
        let url = try #require(bundle.url(forResource: "encoder-priming", withExtension: "mp3"))
        let data = try Data(contentsOf: url)
        let tag = try #require(MP3GaplessInfo.iTunesSMPB(in: data))
        let size = 10 + data[6..<10].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
        let bare = URL.temporaryDirectory.appending(path: "priming-\(UUID().uuidString).mp3")
        defer { try? FileManager.default.removeItem(at: bare) }
        try data.dropFirst(size).write(to: bare)
        // Source: scripts/fixtures.py encode, 100000 samples of its 440 Hz sine, without Xing.
        // The UTF-8 ID3 counts exclude decoder delay; the bare copy isolates native decoder priming.
        for sourceURL in [url, bare] {
            let file = try AVAudioFile(forReading: sourceURL)
            let buffer = try #require(
                AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let samples = try #require(buffer.floatChannelData)[0]
            let alignment = try #require((0...1105).min { error($0) < error($1) })
            let range = tag.playableRange(decodedLength: file.length)
            #expect(
                range.lowerBound == Int64(alignment), "length \(file.length), alignment \(alignment), range \(range)")
            #expect(range.count == 100_000)

            func error(_ offset: Int) -> Double {
                (2000..<6000).reduce(0) { sum, index in
                    let source = 0.125 * sin(2 * Double.pi * 440 * Double(index) / 44100)
                    let difference = Double(samples[index + offset]) - source
                    return sum + difference * difference
                }
            }
        }
        let input = try LabPadding.inspect(url, suffix: "mp3")
        #expect(input.gate == .skip(.iTunesSMPB))
        #expect(input.scan == nil)
    }

    @Test func overflowingMP3TagKeepsFramesOrReportsDecoderRejection() throws {
        let bundle = Bundle(for: FixtureBundle.self)
        let fixture = try #require(bundle.url(forResource: "encoder-priming", withExtension: "mp3"))
        var data = try Data(contentsOf: fixture)
        let field = try #require(data.range(of: Data("00000000000186A0".utf8)))
        data.replaceSubrange(field, with: Data("7FFFFFFFFFFFFFFF".utf8))
        let url = URL.temporaryDirectory.appending(path: "overflow-\(UUID().uuidString).mp3")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        do {
            let file = try AVAudioFile(forReading: url)
            let input = try LabPadding.inspect(url, suffix: "mp3")
            #expect(input.range == 0..<file.length)
        } catch {
            // Apple's file reader can reject an invalid tag before the Lab can inspect its counts.
            let failure = error as NSError
            #expect(failure.domain == NSOSStatusErrorDomain)
            #expect(failure.code == -39)
        }
        #expect(try Data(contentsOf: url) == data)
    }

    @MainActor @Test func theLabRangesReachSchedulingAndSeeking() async throws {
        let first = try file()
        let second = try file()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let plan = LabPadding.plan([
            try LabPadding.inspect(first, suffix: "mp3"),
            try LabPadding.inspect(second, suffix: "mp3"),
        ])
        let ranges = [first: plan.ranges[0], second: plan.ranges[1]]
        let engine = GaplessEngine(manualRendering: true, watchesStarvation: false, renderOnDemand: true)
        defer { engine.discard() }
        engine.fileRange = { url, original in ranges[url] ?? original }
        var failure: PlaybackFailure?
        engine.onEvent = { if case .failed(let reason) = $0 { failure = reason } }
        let tracks = [PlaybackTrack(id: "a", suffix: "wav"), PlaybackTrack(id: "b", suffix: "wav")]
        engine.load(tracks, from: 0, offset: 0.5) { .file($0.id == "a" ? first : second) }
        for _ in 0..<200 where !engine.hasScheduled(movement: 1) && failure == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(failure == nil)
        #expect(engine.hasScheduled(movement: 1))
        #expect(engine.duration(of: 0) == Double(plan.ranges[0].count) / 44100)
        #expect(engine.duration(of: 1) == Double(plan.ranges[1].count) / 44100)
    }
}

private final class FixtureBundle {}
