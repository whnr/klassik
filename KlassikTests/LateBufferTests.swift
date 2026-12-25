import AVFoundation
import Testing

@testable import KlassikEngine

/// Audio that reaches a node that ran dry. The engine runs in real time: its clock moves on while the node is dry,
/// and the clock of the offline render stands still between two passes.
@Suite(.serialized)
struct LateBufferTests {
    private let files = NativeRateTests()

    @MainActor private final class Log {
        var failures: [String] = []
        var scheduled = false
    }

    private func stream(_ name: String, count: Int) throws -> TrackTransfer {
        let data = try Data(contentsOf: try files.wav("\(name).wav", rate: 44_100, channels: 2, count: count))
        let transfer = TrackTransfer(
            songID: name, partial: files.root.appending(path: "\(name).partial"),
            target: files.root.appending(path: "\(name)-done.wav"), url: nil)
        transfer.begin(length: Int64(data.count), validator: nil)
        transfer.append(data)
        transfer.finish(nil)
        return transfer
    }

    /// The second stream opens only after the first has played out. Without the starvation watch the dry node still
    /// plays; with it, the node has paused.
    @MainActor
    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func aStreamThatArrivesAtADryNodeKeepsItsFirstFrames(paused: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: files.root) }
        let (first, second) = (22_050, 22_050)
        let streams = [try stream("0", count: first), try stream("1", count: second)]
        let output = StreamingPlaybackTests.RenderedAudio()
        let log = Log()
        let engine = GaplessEngine(
            rendered: { output.record($0) }, gainNode: false, fadeSeconds: 0, watchesStarvation: paused)
        defer { engine.discard() }
        engine.onEvent = { event in
            switch event {
            case .scheduled(1): log.scheduled = true
            case .failed(let text), .problem(let text): log.failures.append("\(text)")
            default: break
            }
        }
        let tracks = ["0", "1"].map { PlaybackTrack(id: $0, duration: 1, suffix: "wav") }
        engine.load(tracks, from: 0, offset: 0) { [weak engine] track in
            if track.id == "1" {
                while let engine, engine.decodedSeconds != 0 || (paused && engine.pausedAt == nil) {
                    try await Task.sleep(for: .milliseconds(5))
                }
                // The end of the audio passed, and a few more passes follow it.
                try await Task.sleep(for: .milliseconds(50))
            }
            return .stream(streams[Int(track.id)!])
        }
        while !log.scheduled, log.failures.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        // The audio lasts half a second, and the tap delivers whole blocks of a quarter of a second.
        try await Task.sleep(for: .seconds(2))
        #expect(log.failures.isEmpty)

        // No sample of the signal is zero, so the zeros are the wait.
        let heard = output.samples.filter { $0 != 0 }
        let start = NativeRateTests.signal(first)
        let late = NativeRateTests.signal(second)
        try #require(heard.count > first)
        #expect(Array(heard.prefix(first)) == start)
        let rest = Array(heard.dropFirst(first))
        let run = 8
        let lost = (0..<(second - run)).first { late[$0..<($0 + run)].elementsEqual(rest.prefix(run)) }
        let state = "paused \(paused): \(lost ?? -1) frames lost at the start, \(rest.count) of \(second) heard"
        print("late buffer: \(state)")
        let exact = rest == late
        #expect(exact, Comment(rawValue: state))
    }

    /// PROBE: what the node does with a buffer whose time has passed.
    @MainActor @Test(arguments: [false, true], ["past", "none"])
    func probe(paused: Bool, time: String) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        try engine.connectNode(node, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1_024)
        try engine.start()
        defer { engine.stop() }
        let signal = NativeRateTests.signal(4_096)
        func buffer(_ range: Range<Int>) throws -> AVAudioPCMBuffer {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(range.count)))
            buffer.frameLength = buffer.frameCapacity
            for channel in 0..<2 {
                for (index, frame) in range.enumerated() { buffer.floatChannelData![channel][index] = signal[frame] }
            }
            return buffer
        }
        let out = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_024))
        var heard: [Float] = []
        func render(_ passes: Int) throws {
            for _ in 0..<passes {
                let status = try engine.renderOffline(1_024, to: out)
                #expect(status == .success)
                heard += UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength))
            }
        }
        try node.playAudio()
        try render(4)
        let last = node.lastRenderTime
        let player = last.flatMap { node.playerTime(forNodeTime: $0) }
        if paused { node.pause() }
        if paused { try render(2) }
        let from = heard.count
        let past = time == "past"
        for (index, range) in [0..<2_048, 2_048..<4_096].enumerated() {
            let place = AVAudioTime(sampleTime: Int64(3_072 + index * 2_048), atRate: 44_100)
            node.scheduleBuffer(
                try buffer(range), at: past ? place : nil, options: [], completionCallbackType: .dataConsumed,
                completionHandler: nil)
        }
        if paused { try node.playAudio() }
        try render(8)
        let tail = Array(heard.dropFirst(from))
        let sound = tail.filter { $0 != 0 }
        let lead = tail.firstIndex { $0 != 0 } ?? -1
        let lost = (0..<4_088).first { signal[$0..<($0 + 8)].elementsEqual(sound.prefix(8)) } ?? -1
        let clock = "last=\(last?.sampleTime ?? -1) player=\(player?.sampleTime ?? -1)"
        print("node probe: paused=\(paused) time=\(time) \(clock) heard=\(sound.count) lost=\(lost) lead=\(lead)")
    }
}
