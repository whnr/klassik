// swift-format-ignore-file
import AVFoundation
import Foundation
import Synchronization
import Testing

@testable import KlassikEngine

/// A draft-only measurement. It asserts nothing about the audio: each load prints its own result before the next starts.
@Suite(.serialized)
struct GaplessProbeTests {
    private enum Pattern: String, CaseIterable {
        case join
        case drained

        var rate: Double { self == .join ? 96_000 : 44_100 }
        var first: Int { self == .join ? 96_000 : 4_410 }
        var second: Int { self == .join ? 96_000 : 22_050 }
    }

    // The order matters: the offline loads come first, so a crash of the real-time graph cannot lose them.
    private enum Mode: String, CaseIterable {
        case offline
        case realtime
    }

    private struct Material {
        let pattern: Pattern
        let first: URL
        let second: URL
        let stream: Data
        let expected: [[Float]]
    }

    private struct Placement {
        let movement: Int
        let audio: Range<Int64>
        let node: Range<Int64>
        let played: Int64
        let time: UInt64
        let returned: UInt64
        let pcm: [Float]?
    }

    private struct Block: Sendable {
        /// Nil when the render call had no valid sample time.
        let start: Int64?
        let time: UInt64
        let status: Int32
        /// Where the samples of this block start in the trace.
        let index: Int
        let frames: Int
    }

    /// The samples and times of every render call of one load.
    ///
    /// `@unchecked`: one thread writes, and it allocates nothing and takes no lock, because it can be the render
    /// thread. It publishes a block through `count`, and a reader reads only published blocks.
    private final class Trace: @unchecked Sendable {
        private static let frameLimit = 1_048_576
        private static let blockLimit = 32_768

        private let samples = UnsafeMutablePointer<Float>.allocate(capacity: Trace.frameLimit)
        private let records = UnsafeMutablePointer<Block>.allocate(capacity: Trace.blockLimit)
        private let used = Atomic<Int>(0)
        private let count = Atomic<Int>(0)
        private let full = Atomic<Bool>(false)

        deinit {
            samples.deallocate()
            records.deallocate()
        }

        var isFull: Bool { full.load(ordering: .relaxed) }

        func record(_ start: Int64?, _ time: UInt64, _ status: Int32, _ source: UnsafePointer<Float>?, _ frames: Int) {
            let block = count.load(ordering: .relaxed)
            let index = used.load(ordering: .relaxed)
            guard block < Trace.blockLimit, frames >= 0, frames <= Trace.frameLimit - index else {
                full.store(true, ordering: .relaxed)
                return
            }
            var kept = 0
            if let source, frames > 0 {
                (samples + index).initialize(from: source, count: frames)
                kept = frames
            }
            (records + block).initialize(to: Block(start: start, time: time, status: status, index: index, frames: kept))
            used.store(index + kept, ordering: .relaxed)
            count.store(block + 1, ordering: .releasing)
        }

        func snapshot() -> (blocks: [Block], pcm: [Float]) {
            let blocks = Array(UnsafeBufferPointer(start: records, count: count.load(ordering: .acquiring)))
            let frames = blocks.last.map { $0.index + $0.frames } ?? 0
            return (blocks, Array(UnsafeBufferPointer(start: samples, count: frames)))
        }
    }

    private final class Tap: Sendable {
        private let pcm = Mutex([Float]())

        func record(_ buffer: AVReadOnlyAudioPCMBuffer) {
            guard buffer.format.commonFormat == .pcmFormatFloat32, !buffer.format.isInterleaved else { return }
            buffer.withUnsafeAudioBufferList { list in
                let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
                guard let channel = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
                let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
                pcm.withLock { $0.append(contentsOf: samples) }
            }
        }

        var count: Int { pcm.withLock { $0.count } }
        func snapshot() -> [Float] { pcm.withLock { $0 } }
    }

    /// Keeps every processor busy. It uses its own threads: endless work on a global queue would take the queue's
    /// whole thread limit, and the audio frameworks could then wait for that queue for ever.
    private final class Pressure: Sendable {
        private let stopped = Atomic<Bool>(false)

        func start() {
            for _ in 0..<min(12, ProcessInfo.processInfo.activeProcessorCount) {
                Thread { [self] in
                    var value: UInt64 = 1
                    while !stopped.load(ordering: .relaxed) {
                        for _ in 0..<1_000 { value = value &* 1_664_525 &+ 1_013_904_223 }
                        // An impossible value keeps the arithmetic in an optimized build.
                        if value == 0 { return }
                    }
                }.start()
            }
        }

        func stop() { stopped.store(true, ordering: .relaxed) }
    }

    @MainActor private final class Load {
        var placements: [Placement] = []
        var events: [String] = []
        var burstRendered = false
        var ended = false
        var failed = false
        /// The clock offsets that a real-time load reported, with the number of reads.
        var clocks: [Int64: Int] = [:]
        var unavailable = 0

        func read(_ clock: Int64?) {
            if let clock { clocks[clock, default: 0] += 1 } else { unavailable += 1 }
        }
    }

    private struct Comparison {
        var wrong = 0
        /// The wrong frames that are digital silence. The reference is never zero.
        var silent = 0
        var first = -1
        var last = -1
    }

    @MainActor @Test(.timeLimit(.minutes(10)))
    func compareOfflineAndRealtime() async throws {
        let fixture = NativeRateTests()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var materials: [Material] = []
        for pattern in Pattern.allCases { materials.append(try prepare(pattern, fixture)) }
        for mode in Mode.allCases {
            for material in materials {
                let deadline = ContinuousClock.now + .seconds(mode == .offline ? 100 : 55)
                let limit = mode == .offline ? 500 : 20
                var count = 0
                while count < limit, ContinuousClock.now < deadline, !Task.isCancelled {
                    // The pressure can break the real-time output by itself, so every second real-time load goes without.
                    let pressed = mode == .offline || !count.isMultiple(of: 2)
                    let id = "\(material.pattern.rawValue)-\(mode.rawValue)-\(count)"
                    await play(material, mode: mode, pressed: pressed, id: id, root: fixture.root)
                    count += 1
                }
                say("total pattern=\(material.pattern.rawValue) mode=\(mode.rawValue) loads=\(count)")
            }
        }
    }

    /// The test process writes each line at once: the last line before a crash is in the log of both earlier runs.
    private func say(_ line: String) { print("PROBE \(line)") }

    private func prepare(_ pattern: Pattern, _ fixture: NativeRateTests) throws -> Material {
        let first = try fixture.wav("\(pattern.rawValue)-a.wav", rate: pattern.rate, channels: 2, count: pattern.first)
        let second = try fixture.wav("\(pattern.rawValue)-b.wav", rate: pattern.rate, channels: 2, count: pattern.second)
        let expected = [try read(first), try read(second)]
        let exact = expected == [NativeRateTests.signal(pattern.first), NativeRateTests.signal(pattern.second)]
        try #require(exact, "The fixture must hold the reference PCM")
        return Material(
            pattern: pattern, first: first, second: second, stream: try Data(contentsOf: first), expected: expected)
    }

    private func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try #require(buffer.floatChannelData)
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
    }

    @MainActor private func play(_ material: Material, mode: Mode, pressed: Bool, id: String, root: URL) async {
        say("begin load=\(id) pressure=\(pressed)")
        let began = ContinuousClock.now
        let pattern = material.pattern
        let total = pattern.first + pattern.second
        let burst = pattern.second * 2 / 5
        let manual = mode == .offline
        let demand = manual && pattern == .drained
        let load = Load()
        let trace = Trace()
        let tap = Tap()
        let pressure = Pressure()
        if pressed { pressure.start() }

        // The render trace covers the real-time graph, so only the offline graph has a tap.
        var rendered: (@Sendable (AVReadOnlyAudioPCMBuffer) -> Void)?
        if manual { rendered = { tap.record($0) } }
        let engine = GaplessEngine(
            rendered: rendered, manualRendering: manual, gainNode: false, fadeSeconds: 0,
            watchesStarvation: !manual, renderOnDemand: demand)
        engine.probeEnqueue = { movement, audio, node, played, time, returned, pcm in
            load.placements.append(
                Placement(
                    movement: movement, audio: audio, node: node, played: played, time: time, returned: returned,
                    pcm: pcm))
        }
        engine.probeRender = { trace.record($0, $1, $2, $3, $4) }
        engine.onEvent = { [weak engine] event in
            switch event {
            case .scheduled(let index):
                load.events.append("scheduled \(index)")
                if demand, index == 0 { engine?.render(frames: pattern.first) }
                if demand, index == 1 {
                    engine?.render(frames: burst)
                    load.burstRendered = true
                }
            case .movementEnded(let index):
                load.events.append("end \(index)")
                if !demand, index == 1 { load.ended = true }
            case .waiting(let wait): load.events.append("wait \(String(describing: wait))")
            case .failed(let failure), .problem(let failure):
                load.events.append("failure \(failure)")
                load.failed = true
            case .serverFailed(let failure):
                load.events.append("server failure \(failure)")
                load.failed = true
            case .configurationChanged: load.events.append("configuration changed")
            default: break
            }
        }

        var transfer: TrackTransfer?
        if pattern == .drained {
            let made = TrackTransfer(
                songID: id, partial: root.appending(path: "\(id).partial"),
                target: root.appending(path: "\(id).wav"), url: nil)
            made.begin(length: Int64(material.stream.count), validator: nil)
            made.append(material.stream)
            made.finish(nil)
            transfer = made
        }
        let stream = transfer
        let (first, second) = (material.first, material.second)
        let tracks = ["0", "1"].map { PlaybackTrack(id: $0, duration: 1, suffix: "wav") }
        engine.load(tracks, from: 0, offset: 0) { track in
            guard track.id == "0" else { return .file(second) }
            if let stream { return .stream(stream) }
            return .file(first)
        }

        let deadline = ContinuousClock.now + .seconds(8)
        while !load.ended, !load.failed, ContinuousClock.now < deadline {
            if !manual { load.read(engine.probeClock) }
            if load.burstRendered, tap.count > pattern.first {
                // The tap delivers whole blocks, so silence after the audio pushes its last block out.
                engine.render(frames: pattern.second - burst + 44_100)
                load.ended = true
            }
            do { try await Task.sleep(for: .milliseconds(5)) } catch { break }
        }
        if !load.ended, !load.failed { load.events.append("timeout") }
        // The last tap block and the last render pass can come after the end event.
        let settled = ContinuousClock.now + .milliseconds(demand ? 2_000 : 300)
        while ContinuousClock.now < settled, !manual || tap.count < total {
            do { try await Task.sleep(for: .milliseconds(5)) } catch { break }
        }
        let refused = engine.refusedPasses
        engine.probeEnqueue = nil
        engine.discard()
        pressure.stop()

        let seconds = began.duration(to: .now)
        let render = trace.snapshot()
        var fields: [String] = ["result load=\(id)", "pressure=\(pressed)", "seconds=\(seconds)"]
        fields.append("ended=\(load.ended)")
        fields.append("events=\(load.events)")
        fields.append("placements=\(load.placements.count)")
        fields.append("blocks=\(render.blocks.count)")
        fields.append("untimed=\(render.blocks.filter { $0.start == nil }.count)")
        fields.append("traceFull=\(trace.isFull)")
        fields.append("refused=\(refused.refused)/\(refused.rendered)")
        fields.append("clocks=\(load.clocks)")
        fields.append("clockUnavailable=\(load.unavailable)")
        say(fields.joined(separator: " "))
        if manual { reportTap(id, tap.snapshot(), material.expected[0] + material.expected[1], total: total, demand: demand) }

        // The clock gives the position by the criteria. The first sound gives it a second time, as a check, and alone
        // when the clock is unavailable.
        let clock: Int64? = manual ? 0 : load.clocks.max(by: { $0.value < $1.value })?.key
        let sound = soundOffset(render.blocks, render.pcm, load.placements.first, material.expected[0])
        if let clock { report(id, basis: "clock", offset: clock, load.placements, render.blocks, render.pcm, material) }
        if let sound, sound != clock {
            report(id, basis: "sound", offset: sound, load.placements, render.blocks, render.pcm, material)
        }
        if clock == nil, sound == nil { say("sum load=\(id) basis=unavailable") }
        for block in render.blocks where block.status != 0 {
            say("status load=\(id) raw=\(block.start ?? -1) frames=\(block.frames) ns=\(block.time) status=\(block.status)")
        }
    }

    /// The same observation as `NativeRateTests`: the output after its leading silence, or, for the drained stream,
    /// from the start of the engine.
    private func reportTap(_ id: String, _ pcm: [Float], _ reference: [Float], total: Int, demand: Bool) {
        let sound = pcm.firstIndex { $0 != 0 } ?? pcm.count
        let heard = Array((demand ? pcm[...] : pcm[sound...]).prefix(total))
        let result = compare(heard, reference)
        say(
            "tap load=\(id) sound=\(sound) frames=\(heard.count) wrong=\(result.wrong) silent=\(result.silent) "
                + "firstWrong=\(result.first) lastWrong=\(result.last)")
    }

    /// The render position of the player's frame 0, read from the first sound. Nil when the output does not start with
    /// the first samples of the track, because then a loss at the start would look like an offset.
    private func soundOffset(_ blocks: [Block], _ pcm: [Float], _ placement: Placement?, _ track: [Float]) -> Int64? {
        let length = 64
        guard let placement, let first = pcm.firstIndex(where: { $0 != 0 }), first + length <= pcm.count,
            Array(pcm[first..<(first + length)]) == Array(track.prefix(length)),
            let block = blocks.last(where: { $0.frames > 0 && $0.index <= first }), let start = block.start
        else { return nil }
        return start + Int64(first - block.index) - placement.node.lowerBound
    }

    private func compare(_ output: [Float], _ wanted: [Float]) -> Comparison {
        var result = Comparison()
        for index in 0..<min(output.count, wanted.count) where output[index] != wanted[index] {
            result.wrong += 1
            if output[index] == 0 { result.silent += 1 }
            if result.first < 0 { result.first = index }
            result.last = index
        }
        return result
    }

    /// Prints one line for each buffer or segment, and one sum. `offset` is the render position of the player's frame 0.
    private func report(
        _ id: String, basis: String, offset: Int64, _ placements: [Placement], _ blocks: [Block], _ pcm: [Float],
        _ material: Material
    ) {
        var next: Int64 = 0
        var (covered, wrong, silent, gaps) = (0, 0, 0, 0)
        var lead = Int64.max
        for placement in placements {
            let gap = placement.node.lowerBound - next
            next = placement.node.upperBound
            // The first placement waits on a node that does not play yet, so its lead says nothing.
            if placement.node.lowerBound > 0 { lead = min(lead, placement.node.lowerBound - placement.played) }
            let track = material.expected[placement.movement]
            let audio = Int(placement.audio.lowerBound)..<Int(placement.audio.upperBound)
            guard audio.lowerBound >= 0, audio.upperBound <= track.count else {
                say("invalid load=\(id) track=\(placement.movement) audio=\(audio)")
                continue
            }
            let wanted = Array(track[audio])
            let input = placement.pcm.map { compare($0, wanted).wrong + abs($0.count - wanted.count) } ?? 0

            var output: [Float] = []
            var breaks = 0
            var position = placement.node.lowerBound
            var used: [Block] = []
            for block in blocks where block.frames > 0 {
                guard let raw = block.start else { continue }
                let low = max(placement.node.lowerBound, raw - offset)
                let high = min(placement.node.upperBound, raw - offset + Int64(block.frames))
                guard low < high else { continue }
                if low != position { breaks += 1 }
                position = high
                used.append(block)
                let from = block.index + Int(low - (raw - offset))
                output.append(contentsOf: pcm[from..<(from + Int(high - low))])
            }
            let result = compare(output, wanted)
            covered += output.count
            wrong += result.wrong
            silent += result.silent
            gaps += (gap == 0 ? 0 : 1) + breaks

            var fields: [String] = ["place load=\(id)", "basis=\(basis)", "track=\(placement.movement)"]
            fields.append("kind=\(placement.pcm == nil ? "segment" : "buffer")")
            fields.append("audio=\(placement.audio)")
            fields.append("node=\(placement.node)")
            fields.append("gap=\(gap)")
            fields.append("played=\(placement.played)")
            fields.append("ns=\(placement.time)")
            fields.append("returnedNS=\(placement.returned)")
            fields.append("inputWrong=\(input)")
            if let first = used.first {
                fields.append("firstRaw=\(first.start ?? -1)")
                fields.append("delayNS=\(Int64(first.time) - Int64(placement.returned))")
            }
            fields.append("statuses=\(Set(used.map(\.status)).sorted())")
            fields.append("covered=\(output.count)/\(wanted.count)")
            fields.append("breaks=\(breaks)")
            fields.append("wrong=\(result.wrong)")
            fields.append("silent=\(result.silent)")
            fields.append("firstWrong=\(result.first)")
            fields.append("lastWrong=\(result.last)")
            say(fields.joined(separator: " "))
            guard result.first >= 0 else { continue }

            let end = min(result.first + 8, output.count)
            say("lost load=\(id) input=\(wanted[result.first..<end]) output=\(output[result.first..<end])")
            let low = placement.node.lowerBound + Int64(result.first)
            let high = placement.node.lowerBound + Int64(result.last)
            let lost = used.filter { block in
                guard let raw = block.start else { return false }
                return raw - offset <= high && raw - offset + Int64(block.frames) > low
            }
            // A wrong offset makes every block wrong. The first blocks then say enough.
            for block in lost.prefix(12) {
                say("lostBlock load=\(id) raw=\(block.start ?? -1) frames=\(block.frames) ns=\(block.time) status=\(block.status)")
            }
        }
        let total = material.pattern.first + material.pattern.second
        say(
            "sum load=\(id) basis=\(basis) offset=\(offset) covered=\(covered)/\(total) gaps=\(gaps) wrong=\(wrong) "
                + "silent=\(silent) minLead=\(lead == .max ? "none" : String(lead))")
    }
}
