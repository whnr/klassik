import AVFoundation
import Synchronization
import Testing

@testable import KlassikEngine

/// Measures sz-ao42: which way to hand the first audio to the node keeps every frame. Each round runs every case
/// once, in one process. The lines with "ao42" go to unit.log.
@Suite(.serialized)
struct FirstFramesProbeTests {
    private static let rate = 44_100.0
    private static let rounds = 200
    /// One buffer, shorter than a chunk: the node starts and the test renders in one turn of the main actor.
    private static let short = 4_410
    /// Four buffers. The track after it plays as a file segment, because half a second waits before it.
    private static let long = 44_100
    private static let second = 22_050
    private static let pass = 1_024
    private static let tail = 8_192

    private enum Case: String, CaseIterable {
        case main = "1-main"
        case prepared = "2-prepare"
        case untimed = "3-untimed"
        case waited = "4-wait5ms"
        case realTime = "5-realtime"
        case mainSegment = "1-main-segment"
        case untimedSegment = "3-untimed-segment"
        case untimedDrained = "3-untimed-drained"

        var firstAudio: GaplessEngine.FirstAudio {
            switch self {
            case .main, .realTime, .mainSegment: .asMain
            case .prepared: .prepared
            case .untimed, .untimedSegment, .untimedDrained: .untimed
            case .waited: .waited
            }
        }
        var isSegment: Bool { self == .mainSegment || self == .untimedSegment }
        var isJoin: Bool { isSegment || self == .untimedDrained }
        var first: Int { isSegment ? FirstFramesProbeTests.long : FirstFramesProbeTests.short }
        var frames: Int { first + (isJoin ? FirstFramesProbeTests.second : 0) }
    }

    /// Channel 0 of the tap, and the time of each block.
    private final class Tap: Sendable {
        struct Block {
            var sample: Int64
            var host: UInt64
            var frames: Int
        }
        struct State {
            var samples: [Float] = []
            var blocks: [Block] = []
            var sound: Int?
        }
        private let state = Mutex(State())
        var current: State { state.withLock { $0 } }

        /// Whether `count` frames arrived from the first sound on.
        func holds(_ count: Int) -> Bool {
            state.withLock { state in
                guard let sound = state.sound else { return false }
                return state.samples.count >= sound + count
            }
        }

        func block(_ sample: Int64, _ host: UInt64, _ frames: Int) {
            state.withLock { $0.blocks.append(Block(sample: sample, host: host, frames: frames)) }
        }

        func record(_ buffer: AVReadOnlyAudioPCMBuffer) {
            guard buffer.format.commonFormat == .pcmFormatFloat32, !buffer.format.isInterleaved else { return }
            let frames = Int(buffer.frameLength)
            buffer.withUnsafeAudioBufferList { list in
                let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
                state.withLock { state in
                    guard let source = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
                    let block = UnsafeBufferPointer(start: source, count: frames)
                    if state.sound == nil, let index = block.firstIndex(where: { $0 != 0 }) {
                        state.sound = state.samples.count + index
                    }
                    state.samples.append(contentsOf: block)
                }
            }
        }
    }

    @MainActor private final class Record {
        var output: [Float] = []
        var began = false
        var scheduled = false
        var problem: String?
    }

    /// What one run played. Each sample names its frame, so a loss, a repeat and a shift are exact counts.
    private struct Reading {
        /// The silent frames before the first sound. -1 means that nothing sounded, or that no time was known.
        var silence = -1
        /// The frame of the signal that sounds first.
        var begins = -1
        var lost = 0
        /// Samples that name no frame, or a frame that sounded before.
        var foreign = 0
        /// Silent frames between the first and the last sound.
        var gap = 0
        var jumps: [String] = []
        var segments = 0
        var problem: String?

        var isWhole: Bool { lost == 0 && foreign == 0 && gap == 0 && jumps.isEmpty && problem == nil }

        init(_ samples: [Float], frames: Int) {
            var seen = [Bool](repeating: false, count: frames)
            var heard = 0
            var quiet = 0
            var last = -1
            for (index, sample) in samples.enumerated() {
                if sample == 0 {
                    quiet += 1
                    continue
                }
                let frame = FirstFramesProbeTests.frame(of: sample)
                if silence < 0 {
                    silence = index
                    begins = frame
                } else if quiet > 0 {
                    gap += quiet
                    jumps.append("\(quiet) silent after \(last)")
                }
                quiet = 0
                if frame != last + 1 { jumps.append("\(last) to \(frame)") }
                last = frame
                guard frame >= 0, frame < frames, !seen[frame] else {
                    foreign += 1
                    continue
                }
                seen[frame] = true
                heard += 1
            }
            lost = frames - heard
        }

        var text: String {
            var parts: [String] = ["silence=\(silence)", "begins=\(begins)", "lost=\(lost)", "foreign=\(foreign)"]
            parts.append("gap=\(gap)")
            parts.append("segments=\(segments)")
            parts.append("jumps=\(jumps.prefix(6))")
            if let problem { parts.append("problem=\(problem)") }
            return parts.joined(separator: " ")
        }
    }

    private struct Files {
        var streams: [Int: Data] = [:]
        /// The second track, by the length of the first.
        var seconds: [Int: URL] = [:]
    }

    /// No sample is 0, and every value is exact in 32 bits.
    private static func sample(of frame: Int) -> Float { Float(frame + 16_384) / 131_072 }
    private static func frame(of sample: Float) -> Int { Int((sample * 131_072).rounded()) - 16_384 }

    private static func wav(_ url: URL, from start: Int, count: Int) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(count)))
        buffer.frameLength = buffer.frameCapacity
        let channels = try #require(buffer.floatChannelData)
        for index in 0..<count {
            channels[0][index] = sample(of: start + index)
            channels[1][index] = sample(of: start + index)
        }
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        try AVAudioFile(forWriting: url, settings: settings).write(from: buffer)
    }

    private static func histogram(_ values: [Int]) -> String {
        var counts: [Int: Int] = [:]
        for value in values { counts[value, default: 0] += 1 }
        let sorted = counts.sorted { $0.key < $1.key }
        return "[" + sorted.map { "\($0.key): \($0.value)" }.joined(separator: ", ") + "]"
    }

    @MainActor @Test func whichStartKeepsTheFirstFrames() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "first-frames-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var files = Files()
        for length in [Self.short, Self.long] {
            let first = root.appending(path: "first\(length).wav")
            let second = root.appending(path: "second\(length).wav")
            try Self.wav(first, from: 0, count: length)
            try Self.wav(second, from: length, count: Self.second)
            files.streams[length] = try Data(contentsOf: first)
            files.seconds[length] = second
        }
        var readings: [Case: [Reading]] = [:]
        let cases = Case.allCases
        for round in 0..<Self.rounds {
            // The order turns, so that no case always follows the same one.
            for step in cases.indices {
                let kind = cases[(round + step) % cases.count]
                let reading = try await run(kind, round: round, files: files, root: root)
                readings[kind, default: []].append(reading)
                guard !reading.isWhole || reading.silence != 0 else { continue }
                print("ao42 run=\(round) case=\(kind.rawValue) \(reading.text)")
            }
            // A job that ends early still leaves counts.
            if round % 50 == 49 {
                for kind in cases { print(Self.summary(kind, readings[kind] ?? [])) }
            }
        }
        let problems = readings.values.joined().compactMap(\.problem)
        #expect(problems.isEmpty, "\(problems.count) runs did not finish: \(problems.prefix(3))")
    }

    private static func summary(_ kind: Case, _ all: [Reading]) -> String {
        let late = all.filter { $0.silence > 0 }
        var parts: [String] = ["ao42 TOTAL case=\(kind.rawValue)", "runs=\(all.count)"]
        parts.append("whole=\(all.count(where: { $0.isWhole }))")
        parts.append("runsWithLoss=\(all.count(where: { $0.lost > 0 }))")
        parts.append("lost=\(histogram(all.map(\.lost)))")
        parts.append("begins=\(histogram(all.map(\.begins)))")
        parts.append("silence=\(histogram(all.map(\.silence)))")
        parts.append("late=\(late.count)")
        parts.append("lateButWhole=\(late.count(where: { $0.isWhole }))")
        parts.append("gap=\(histogram(all.map(\.gap)))")
        parts.append("foreign=\(histogram(all.map(\.foreign)))")
        parts.append("segments=\(histogram(all.map(\.segments)))")
        parts.append("problems=\(all.count(where: { $0.problem != nil }))")
        return parts.joined(separator: " ")
    }

    @MainActor private func run(_ kind: Case, round: Int, files: Files, root: URL) async throws -> Reading {
        let data = try #require(files.streams[kind.first])
        let next = try #require(files.seconds[kind.first])
        let name = "\(kind.rawValue)-\(round)"
        let transfer = TrackTransfer(
            songID: name, partial: root.appending(path: "\(name).partial"), target: root.appending(path: "\(name).wav"),
            url: nil)
        transfer.begin(length: Int64(data.count), validator: nil)
        transfer.append(data)
        transfer.finish(nil)
        let tap = Tap()
        let record = Record()
        // Growth of the array between two passes would slow the burst.
        record.output.reserveCapacity(kind.frames + Self.tail)
        let offline = kind != .realTime
        let engine = GaplessEngine(
            rendered: { tap.record($0) }, manualRendering: offline, gainNode: false, fadeSeconds: 0,
            watchesStarvation: false, renderOnDemand: offline)
        defer { engine.discard() }
        engine.firstAudio = kind.firstAudio
        engine.tapProbe = { tap.block($0, $1, $2) }
        engine.offlineProbe = { buffer in
            guard let source = buffer.floatChannelData?[0] else { return }
            record.output.append(contentsOf: UnsafeBufferPointer(start: source, count: Int(buffer.frameLength)))
        }
        engine.onEvent = { [weak engine] event in
            switch event {
            case .waiting(.none) where kind.isSegment && !record.began:
                // The node started in this turn of the main actor. The first pass follows at once.
                record.began = true
                engine?.render(frames: Self.pass)
            case .scheduled(0) where offline && !kind.isSegment:
                engine?.render(frames: kind.first)
                if !kind.isJoin { engine?.render(frames: Self.tail) }
                record.scheduled = !kind.isJoin
            case .scheduled(0) where !offline: record.scheduled = true
            case .scheduled(1):
                if !kind.isSegment { engine?.render(frames: Self.second + Self.tail) }
                record.scheduled = true
            case .failed(let failure), .problem(let failure): record.problem = "\(failure)"
            default: break
            }
        }
        let tracks = (0..<(kind.isJoin ? 2 : 1)).map { PlaybackTrack(id: String($0), duration: 1, suffix: "wav") }
        engine.load(tracks, from: 0, offset: 0) { $0.id == "0" ? .stream(transfer) : .file(next) }
        let limit = ContinuousClock.now + .seconds(5)
        while record.problem == nil, ContinuousClock.now < limit {
            if record.scheduled, offline || tap.holds(kind.frames) { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        if kind.isSegment, record.scheduled {
            // The node gets time to read the file, so a loss at the join comes from the place of the segment.
            try await Task.sleep(for: .milliseconds(50))
            engine.render(frames: kind.frames - Self.pass + Self.tail)
        }
        let heard = tap.current
        var reading = Reading(offline ? record.output : heard.samples, frames: kind.frames)
        if !offline { reading.silence = playerTime(of: heard, on: engine) }
        reading.segments = engine.segments
        reading.problem = record.problem
        if reading.problem == nil, !record.scheduled { reading.problem = "not scheduled in time" }
        if reading.problem == nil, reading.begins < 0 { reading.problem = "no sound" }
        return reading
    }

    /// The player time of the first sound: the frames that the node played as silence since its start. A real-time tap
    /// also holds the silence before that start.
    @MainActor private func playerTime(of heard: Tap.State, on engine: GaplessEngine) -> Int {
        guard let sound = heard.sound, let node = engine.probeNode else { return -1 }
        var start = 0
        for block in heard.blocks {
            defer { start += block.frames }
            guard sound < start + block.frames else { continue }
            guard block.sample >= 0, block.host > 0 else { return -1 }
            let time = AVAudioTime(hostTime: block.host, sampleTime: block.sample, atRate: Self.rate)
            guard let player = node.playerTime(forNodeTime: time) else { return -1 }
            return Int(player.sampleTime) + sound - start
        }
        return -1
    }
}
