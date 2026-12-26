import AVFoundation
import Synchronization
import Testing

@testable import KlassikEngine

/// A draft-only measurement. The test records failures and continues to the next load.
@Suite(.serialized)
struct GaplessProbeTests {
    private enum Pattern: String, CaseIterable {
        case join
        case drained

        var rate: Double { self == .join ? 96_000 : 44_100 }
        var first: Int { self == .join ? 96_000 : 4_410 }
        var second: Int { self == .join ? 96_000 : 22_050 }
    }

    private enum Mode: String, CaseIterable {
        case offline
        case realtime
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
        let start: Int64
        let time: UInt64
        let status: Int32
        let pcm: [Float]

        var end: Int64 { start + Int64(pcm.count) }
    }

    private final class Trace: Sendable {
        // Only the render callback writes these blocks. The test reads them after discard.
        private let blocks = Mutex([Block]())

        func record(_ start: Int64, _ time: UInt64, _ status: Int32, _ pcm: [Float]) {
            blocks.withLock { $0.append(Block(start: start, time: time, status: status, pcm: pcm)) }
        }

        func snapshot() -> [Block] { blocks.withLock { $0 } }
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

    private final class Pressure: Sendable {
        private let stopped = Atomic<Bool>(false)
        private let iterations = Atomic<UInt64>(0)

        init() {
            let workers = min(12, ProcessInfo.processInfo.activeProcessorCount)
            print("PROBE pressure workers=\(workers)")
            for _ in 0..<workers {
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    var value: UInt64 = 1
                    while !stopped.load(ordering: .relaxed) {
                        for _ in 0..<10_000 { value = value &* 1_664_525 &+ 1_013_904_223 }
                        _ = iterations.wrappingAdd(value, ordering: .relaxed)
                    }
                }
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
        var clockOffset: Int64?
        var clockChanges = 0

        func clock(_ offset: Int64) {
            if let clockOffset, clockOffset != offset { clockChanges += 1 }
            clockOffset = offset
        }
    }

    @MainActor @Test(.timeLimit(.minutes(10)))
    func compareOfflineAndRealtime() async throws {
        let fixture = NativeRateTests()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        for pattern in Pattern.allCases {
            let first = try fixture.wav(
                "\(pattern.rawValue)-a.wav", rate: pattern.rate, channels: 2, count: pattern.first)
            let second = try fixture.wav(
                "\(pattern.rawValue)-b.wav", rate: pattern.rate, channels: 2, count: pattern.second)
            let stream = try Data(contentsOf: first)
            let expected = [NativeRateTests.signal(pattern.first), NativeRateTests.signal(pattern.second)]
            let disk = [try read(first), try read(second)]
            try #require(disk == expected, "The fixture must hold the reference PCM")
            for mode in Mode.allCases {
                let pressure = Pressure()
                defer { pressure.stop() }
                let deadline = ContinuousClock.now + .seconds(mode == .offline ? 100 : 55)
                let limit = mode == .offline ? 500 : 20
                var count = 0
                while count < limit, ContinuousClock.now < deadline {
                    let id = "\(pattern.rawValue)-\(mode.rawValue)-\(count)"
                    await play(
                        pattern, mode: mode, id: id, root: fixture.root, first: first, second: second,
                        stream: stream, expected: disk)
                    count += 1
                }
                print("PROBE total pattern=\(pattern.rawValue) mode=\(mode.rawValue) loads=\(count)")
            }
        }
    }

    private func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try #require(buffer.floatChannelData)
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
    }

    @MainActor private func play(
        _ pattern: Pattern, mode: Mode, id: String, root: URL, first: URL, second: URL, stream: Data,
        expected: [[Float]]
    ) async {
        print("PROBE begin load=\(id)")
        let start = DispatchTime.now().uptimeNanoseconds
        let load = Load()
        let trace = Trace()
        let tap = Tap()
        let manual = mode == .offline
        let demand = manual && pattern == .drained
        let engine = GaplessEngine(
            rendered: { tap.record($0) }, manualRendering: manual, gainNode: false, fadeSeconds: 0,
            watchesStarvation: !manual, renderOnDemand: demand)
        engine.probeEnqueue = { [weak engine] movement, audio, node, played, time, returned, pcm in
            load.placements.append(
                Placement(
                    movement: movement, audio: audio, node: node, played: played, time: time, returned: returned,
                    pcm: pcm))
            if let clock = engine?.probeClock { load.clock(clock.node - clock.player) }
        }
        engine.probeRender = { trace.record($0, $1, $2, $3) }
        engine.onEvent = { [weak engine] event in
            switch event {
            case .scheduled(let index):
                load.events.append("scheduled \(index)")
                if demand, index == 0 { engine?.render(frames: pattern.first) }
                if demand, index == 1 {
                    let burst = pattern.second * 2 / 5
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
            default: break
            }
        }
        defer {
            engine.probeEnqueue = nil
            engine.discard()
            report(id, mode: mode, start: start, load: load, blocks: trace.snapshot(), expected: expected)
            let pcm = tap.snapshot()
            let sound = pcm.firstIndex { $0 != 0 } ?? pcm.count
            let reference = expected.flatMap { $0 }
            let heard = demand ? pcm[...] : pcm.dropFirst(sound)
            let wrong = zip(heard, reference).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
            print(
                "PROBE tap load=\(id) sound=\(sound) frames=\(heard.count) wrong=\(wrong.count) "
                    + "firstWrong=\(wrong.first ?? -1) lastWrong=\(wrong.last ?? -1)")
        }

        let transfer = TrackTransfer(
            songID: id, partial: root.appending(path: "\(id).partial"),
            target: root.appending(path: "\(id).wav"), url: nil)
        if pattern == .drained {
            transfer.begin(length: Int64(stream.count), validator: nil)
            transfer.append(stream)
            transfer.finish(nil)
        }
        let tracks = ["0", "1"].map { PlaybackTrack(id: $0, duration: 1, suffix: "wav") }
        engine.load(tracks, from: 0, offset: 0) { track in
            if track.id == "0" { return pattern == .drained ? .stream(transfer) : .file(first) }
            return .file(second)
        }
        let deadline = ContinuousClock.now + .seconds(8)
        while !load.ended, !load.failed, ContinuousClock.now < deadline {
            if !manual, let clock = engine.probeClock { load.clock(clock.node - clock.player) }
            if demand, load.burstRendered, tap.count > pattern.first {
                engine.render(frames: pattern.second - pattern.second * 2 / 5 + 44_100)
                load.burstRendered = false
                load.ended = true
            }
            do { try await Task.sleep(for: .milliseconds(5)) } catch { break }
        }
        if !load.ended, !load.failed { load.events.append("timeout") }
        if demand, load.ended {
            while tap.count < pattern.first + pattern.second, ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(5)) } catch { break }
            }
        } else if !demand {
            // The final callback can precede the end of the render pass.
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {}
        }
        if !manual, let clock = engine.probeClock { load.clock(clock.node - clock.player) }
    }

    private func digest(_ pcm: [Float]) -> String {
        var hash: UInt64 = 1_469_598_103_934_665_603
        for sample in pcm { hash = (hash ^ UInt64(sample.bitPattern)) &* 1_099_511_628_211 }
        return String(hash, radix: 16)
    }

    @MainActor private func report(
        _ id: String, mode: Mode, start: UInt64, load: Load, blocks: [Block], expected: [[Float]]
    ) {
        let offset = mode == .offline ? 0 : load.clockOffset
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        let firstSound = blocks.first { $0.pcm.contains { $0 != 0 } }
        let soundFrame = firstSound.map { block in
            block.start + Int64(block.pcm.firstIndex { $0 != 0 } ?? 0)
        }
        print(
            "PROBE load=\(id) seconds=\(elapsed) events=\(load.events) blocks=\(blocks.count) "
                + "offset=\(String(describing: offset)) changes=\(load.clockChanges) "
                + "firstSoundRaw=\(String(describing: soundFrame))")
        var nextPlacement: Int64 = 0
        for placement in load.placements {
            let placementGap = placement.node.lowerBound - nextPlacement
            nextPlacement = placement.node.upperBound
            let audio = Int(placement.audio.lowerBound)..<Int(placement.audio.upperBound)
            guard expected.indices.contains(placement.movement),
                expected[placement.movement].indices.contains(audio.lowerBound),
                audio.upperBound <= expected[placement.movement].count
            else {
                print("PROBE invalid load=\(id) track=\(placement.movement) audio=\(audio)")
                continue
            }
            let wanted = Array(expected[placement.movement][audio])
            let input = placement.pcm ?? wanted
            let inputWrong = zip(input, wanted).filter { $0.0 != $0.1 }.count + abs(input.count - wanted.count)
            var output: [Float] = []
            var gaps = 0
            var next = placement.node.lowerBound
            var firstRender: Block?
            var statuses: [Int32] = []
            if let offset {
                for block in blocks {
                    let begin = max(placement.node.lowerBound, block.start - offset)
                    let end = min(placement.node.upperBound, block.end - offset)
                    guard begin < end else { continue }
                    if firstRender == nil { firstRender = block }
                    statuses.append(block.status)
                    if begin != next { gaps += 1 }
                    next = end
                    let low = Int(begin + offset - block.start)
                    let high = Int(end + offset - block.start)
                    output.append(contentsOf: block.pcm[low..<high])
                }
            }
            let wrong = zip(output, wanted).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
            let firstWrong = wrong.first ?? -1
            let lastWrong = wrong.last ?? -1
            let zeros = output.filter { $0 == 0 }.count
            let renderTime = firstRender.map { Int64($0.time) - Int64(placement.time) }
            let renderStart = firstRender.map { $0.start }
            print(
                "PROBE enqueue load=\(id) track=\(placement.movement) audio=\(placement.audio) "
                    + "node=\(placement.node) played=\(placement.played) gap=\(placementGap) ns=\(placement.time) "
                    + "returnedNS=\(placement.returned) kind=\(placement.pcm == nil ? "segment" : "buffer") "
                    + "input=\(digest(input)) "
                    + "inputWrong=\(inputWrong) inputZeros=\(input.filter { $0 == 0 }.count) "
                    + "inputHead=\(input.prefix(4))")
            print(
                "PROBE render load=\(id) node=\(placement.node) firstRaw=\(String(describing: renderStart)) "
                    + "delayNS=\(String(describing: renderTime)) status=\(Set(statuses).sorted()) "
                    + "covered=\(output.count) gaps=\(gaps) output=\(digest(output)) zeros=\(zeros) "
                    + "wrong=\(wrong.count) firstWrong=\(firstWrong) lastWrong=\(lastWrong) "
                    + "outputHead=\(output.prefix(4))")
            if firstWrong >= 0 {
                let end = min(firstWrong + 8, output.count, wanted.count)
                print("PROBE lost load=\(id) input=\(wanted[firstWrong..<end]) output=\(output[firstWrong..<end])")
                if let offset {
                    let low = placement.node.lowerBound + Int64(firstWrong)
                    let high = placement.node.lowerBound + Int64(lastWrong)
                    for block in blocks where block.start - offset <= high && block.end - offset > low {
                        print(
                            "PROBE lostBlock load=\(id) raw=\(block.start) frames=\(block.pcm.count) "
                                + "ns=\(block.time) status=\(block.status)")
                    }
                }
            }
        }
        for block in blocks where block.status != 0 {
            print("PROBE status load=\(id) raw=\(block.start) ns=\(block.time) status=\(block.status)")
        }
    }
}
