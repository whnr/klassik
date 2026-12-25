import AVFoundation
import Synchronization
import Testing

@testable import KlassikEngine

/// Measures sz-ao42: repeats `NativeRateTests.aFileThatFollowsADrainedStreamKeepsItsFirstFrames` in one process and
/// reads each stage of the output, so that a loss names its cause. The lines with "ao42" go to unit.log.
@Suite(.serialized)
struct DrainedStreamProbeTests {
    private static let rate = 44_100.0
    private static let first = 4_410
    private static let second = 22_050
    private static let repeats = 200

    private enum Cause: String, CaseIterable {
        case none
        /// The output buffer is damaged and every pass was a success: the node was silent.
        case nodeA = "A"
        /// The engine refused a pass, and `render(frames:)` went on.
        case refusedB = "B"
        /// The output buffer is good and the tap is damaged.
        case tapC = "C"
    }

    /// Channel 0 of the tap, in the order in which its blocks arrive.
    private final class Tap: Sendable {
        struct State {
            var samples: [Float] = []
            var times: [Int64] = []
            var frames: [Int] = []
            var unreadable = 0
        }
        private let state = Mutex(State())
        var current: State { state.withLock { $0 } }
        var count: Int { state.withLock { $0.samples.count } }

        func block(at time: Int64, frames: Int) {
            state.withLock { state in
                state.times.append(time)
                state.frames.append(frames)
            }
        }

        func record(_ buffer: AVReadOnlyAudioPCMBuffer) {
            let readable = buffer.format.commonFormat == .pcmFormatFloat32 && !buffer.format.isInterleaved
            let frames = Int(buffer.frameLength)
            buffer.withUnsafeAudioBufferList { list in
                let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
                state.withLock { state in
                    guard readable, let source = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else {
                        state.unreadable += 1
                        return
                    }
                    state.samples.append(contentsOf: UnsafeBufferPointer(start: source, count: frames))
                }
            }
        }
    }

    @MainActor private final class Record {
        var log: [String] = []
        /// One entry for each pass: status (-99 after a throw), frames asked for, move of the clock, frames returned.
        var passes: [(status: Int, asked: Int, moved: Int64, returned: Int)] = []
        var output: [Float] = []

        func pass(
            _ status: AVAudioEngineManualRenderingStatus?, _ asked: Int, _ moved: Int64, _ buffer: AVAudioPCMBuffer
        ) {
            let returned = Int(buffer.frameLength)
            passes.append((status?.rawValue ?? -99, asked, moved, returned))
            guard status == .success, let source = buffer.floatChannelData?[0] else { return }
            output.append(contentsOf: UnsafeBufferPointer(start: source, count: returned))
        }
    }

    /// One stage of the output against the signal, from its first sound on, as the original test compares it.
    private struct Reading {
        var held = 0
        var sound = -1
        /// Frames that differ by more than rounding.
        var wrong = 0
        var firstWrong = -1
        /// Frames that are not bit-exact.
        var inexact = 0
        var missing = 0
        /// The frame of the signal that sounds first.
        var begins = -1
        /// Runs of digital silence before the last sound.
        var silences: [Range<Int>] = []

        var isDamaged: Bool { wrong > 0 || missing > 0 }

        init(_ samples: [Float], expected: [Float]) {
            held = samples.count
            sound = samples.firstIndex { $0 != 0 } ?? -1
            let output = sound < 0 ? [] : Array(samples[sound...].prefix(expected.count))
            missing = expected.count - output.count
            for index in output.indices where output[index] != expected[index] {
                inexact += 1
                guard abs(output[index] - expected[index]) > 1e-4 else { continue }
                if wrong == 0 { firstWrong = index }
                wrong += 1
            }
            guard isDamaged || sound != 0 else { return }
            begins = Self.position(of: Array(output.prefix(16)), in: expected)
            var start: Int?
            for (index, sample) in samples.enumerated() {
                if sample == 0 {
                    start = start ?? index
                } else if let from = start {
                    if index - from >= 8 { silences.append(from..<index) }
                    start = nil
                }
            }
        }

        private static func position(of head: [Float], in expected: [Float]) -> Int {
            guard !head.isEmpty, expected.count >= head.count else { return -1 }
            var best = (at: -1, error: Float.infinity)
            for at in 0...(expected.count - head.count) {
                var error: Float = 0
                for index in head.indices { error += abs(expected[at + index] - head[index]) }
                if error < best.error { best = (at, error) }
            }
            return best.at
        }

        var text: String {
            guard isDamaged || sound != 0 else { return "good, inexact=\(inexact)" }
            let parts: [String] = [
                "wrong=\(wrong)", "firstWrong=\(firstWrong)", "missing=\(missing)", "held=\(held)", "sound=\(sound)",
                "begins=\(begins)", "silences=\(silences.prefix(6))",
            ]
            return parts.joined(separator: " ")
        }
    }

    private struct Outcome {
        var cause = Cause.none
        var refused = 0
        var clockOff = 0
        var late = false
        var tapSettled = false
        var statuses: [Int: Int] = [:]
    }

    @MainActor @Test func whichStageLosesTheFirstFrames() async throws {
        var outcomes: [Outcome] = []
        for index in 0..<Self.repeats { outcomes.append(try await run(index)) }
        var statuses: [Int: Int] = [:]
        for outcome in outcomes { statuses.merge(outcome.statuses, uniquingKeysWith: +) }
        var parts: [String] = ["ao42 TOTAL runs=\(outcomes.count)"]
        for cause in Cause.allCases {
            parts.append("\(cause.rawValue)=\(outcomes.count(where: { $0.cause == cause }))")
        }
        parts.append("runsWithRefusedPass=\(outcomes.count(where: { $0.refused > 0 }))")
        parts.append("runsWithClockOff=\(outcomes.count(where: { $0.clockOff > 0 }))")
        parts.append("runsWithLateSound=\(outcomes.count(where: { $0.late }))")
        parts.append("tapGoodAfterWait=\(outcomes.count(where: { $0.tapSettled }))")
        parts.append("statuses=\(statuses)")
        let summary = parts.joined(separator: " ")
        print(summary)
        let damaged = outcomes.count(where: { $0.cause != .none })
        #expect(damaged == 0, Comment(rawValue: summary))
    }

    @MainActor private func run(_ index: Int) async throws -> Outcome {
        let source = NativeRateTests()
        let root = source.root
        defer { try? FileManager.default.removeItem(at: root) }
        let (rate, first, second) = (Self.rate, Self.first, Self.second)
        let data = try Data(contentsOf: try source.wav("late.wav", rate: rate, channels: 2, count: first))
        let file = try source.wav("next.wav", rate: rate, channels: 2, count: second)
        let transfer = TrackTransfer(
            songID: "0", partial: root.appending(path: "0.partial"), target: root.appending(path: "0.wav"), url: nil)
        transfer.begin(length: Int64(data.count), validator: nil)
        transfer.append(data)
        transfer.finish(nil)
        let tap = Tap()
        let record = Record()
        // Growth of the array between two passes would slow the burst that the original test renders.
        record.output.reserveCapacity(first + second + Int(rate))
        let engine = GaplessEngine(
            rendered: { tap.record($0) }, manualRendering: true, gainNode: false, fadeSeconds: 0,
            watchesStarvation: false, renderOnDemand: true)
        defer { engine.discard() }
        engine.offlineProbe = { record.pass($0, $1, $2, $3) }
        engine.tapProbe = { tap.block(at: $0, frames: $1) }
        engine.onEvent = { [weak engine] event in
            switch event {
            case .scheduled(0): engine?.render(frames: first)
            case .scheduled(1):
                engine?.render(frames: second + Int(rate))
                record.log.append("rendered")
            case .failed(let text), .problem(let text): record.log.append("failed \(text)")
            default: break
            }
        }
        let tracks = ["0", "1"].map { PlaybackTrack(id: $0, duration: 1, suffix: "wav") }
        engine.load(tracks, from: 0, offset: 0) { $0.id == "0" ? .stream(transfer) : .file(file) }
        let expected = NativeRateTests.signal(first) + NativeRateTests.signal(second)
        for _ in 0..<200 where record.log.isEmpty || tap.count < expected.count {
            try await Task.sleep(for: .milliseconds(10))
        }
        let heard = Reading(tap.current.samples, expected: expected)
        let output = Reading(record.output, expected: expected)
        var outcome = Outcome()
        outcome.refused = record.passes.count(where: { $0.status != 0 })
        outcome.clockOff = record.passes.count(where: {
            $0.moved != Int64($0.asked) || $0.returned != $0.asked
        })
        outcome.late = output.sound != 0 || heard.sound != 0
        for pass in record.passes { outcome.statuses[pass.status, default: 0] += 1 }
        if output.isDamaged || heard.isDamaged {
            outcome.cause = outcome.refused > 0 ? .refusedB : output.isDamaged ? .nodeA : .tapC
        }
        let line: [String] = [
            "ao42 run=\(index)", "cause=\(outcome.cause.rawValue)", "log=\(record.log)", "statuses=\(outcome.statuses)",
            "clockOff=\(outcome.clockOff)", "output(\(output.text))", "tap(\(heard.text))",
        ]
        print(line.joined(separator: " "))
        guard outcome.cause != .none || outcome.refused > 0 || outcome.clockOff > 0 || outcome.late else {
            return outcome
        }
        // A block that only came late is in the tap now. A lost block is not.
        try await Task.sleep(for: .milliseconds(300))
        let settled = tap.current
        let after = Reading(settled.samples, expected: expected)
        outcome.tapSettled = heard.isDamaged && !after.isDamaged
        let odd = record.passes.enumerated().filter { entry in
            entry.offset < 8 || entry.element.status != 0 || entry.element.moved != Int64(entry.element.asked)
        }
        for (offset, pass) in odd.prefix(24) { print("ao42 run=\(index) pass=\(offset) \(pass)") }
        let tail: [String] = [
            "ao42 run=\(index)", "tapAfterWait(\(after.text))", "unreadable=\(settled.unreadable)",
            "times=\(settled.times.prefix(12))", "frames=\(settled.frames.prefix(12))",
        ]
        print(tail.joined(separator: " "))
        return outcome
    }
}
