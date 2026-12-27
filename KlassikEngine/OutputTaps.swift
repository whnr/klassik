import AVFoundation
import Synchronization

/// Receives the final output of one graph of a `GaplessEngine`, block by block. Each graph gets its own sink, so a
/// sink has one producer. `tap` runs on the system's tap queue and must not wait.
public protocol OutputTapSink: AnyObject, Sendable {
    /// `seconds` places the first frame of the block on one timeline that all graphs of an engine share. A real engine
    /// uses the host clock, so that a graph that fades out and a graph that fades in meet at the time they sounded.
    func tap(_ buffer: AVReadOnlyAudioPCMBuffer, atSeconds seconds: Double)
    /// The graph's tap is gone. No block follows.
    func finish()
}

/// Makes the sink of a graph that starts at `startSeconds` on the timeline of the sinks.
public typealias OutputTapSource = @Sendable (_ startSeconds: Double) -> any OutputTapSink

/// Owns the taps that can still deliver sound, including the taps of retiring graphs.
@MainActor
final class OutputTaps {
    nonisolated static let seconds = 0.1

    private var source: OutputTapSource?
    /// Register the sink before retirement so the capture holds the time that the incoming graph can still add to.
    private var pendingSink: (any OutputTapSink)?
    private var taps: [GraphTap] = []

    func setSource(_ source: OutputTapSource?) {
        for tap in taps { tap.remove() }
        taps = []
        dropPendingSink()
        self.source = source
    }

    func register(start: Double?) {
        dropPendingSink()
        pendingSink = source?(start ?? Self.hostSeconds())
    }

    func dropPendingSink() {
        pendingSink?.finish()
        pendingSink = nil
    }

    func tap(for engine: AVAudioEngine) -> GraphTap? {
        taps.first { $0.engine === engine }
    }

    private static func hostSeconds() -> Double {
        AVAudioTime.seconds(forHostTime: mach_absolute_time())
    }

    func install(on engine: AVAudioEngine, offline: Bool, epoch: Double, pumped: Int64) {
        guard let source, tap(for: engine) == nil else { return }
        let mixer = engine.mainMixerNode
        let tapFormat = mixer.outputFormat(forBus: 0)
        guard tapFormat.sampleRate > 0 else { return }
        let rate = tapFormat.sampleRate
        let start = offline ? epoch + Double(pumped) / rate : Self.hostSeconds()
        let sink = pendingSink ?? source(start)
        pendingSink = nil
        let gate = TapGate()
        let stamper = TapStamper(offline: offline, start: start, rate: rate)
        do {
            try mixer.installAudioTap(
                onBus: 0, bufferSize: AVAudioFrameCount((rate * Self.seconds).rounded()), format: tapFormat
            ) { buffer, time in
                if gate.open.load(ordering: .acquiring) {
                    sink.tap(buffer, atSeconds: stamper.seconds(of: time, frames: Int(buffer.frameLength)))
                }
            }
        } catch {
            sink.finish()
            return
        }
        taps.removeAll { $0.removed }
        taps.append(GraphTap(engine: engine, sink: sink, gate: gate))
    }
}

/// Closed when a tap leaves its engine, so that a block already queued is dropped.
private final class TapGate: Sendable {
    let open = Atomic<Bool>(true)
}

/// Gives each block of one tap its time. The tap queue is the only caller.
private final class TapStamper: @unchecked Sendable {
    private let offline: Bool
    private let rate: Double
    private var next: Double

    init(offline: Bool, start: Double, rate: Double) {
        self.offline = offline
        self.rate = rate
        next = start
    }

    /// An offline engine and a time without a host clock follow on from the block before. A real engine's host time
    /// is the start of the block.
    func seconds(of time: AVAudioTime, frames: Int) -> Double {
        let start = !offline && time.isHostTimeValid ? AVAudioTime.seconds(forHostTime: time.hostTime) : next
        next = start + Double(frames) / rate
        return start
    }
}

/// The tap of one graph.
@MainActor
final class GraphTap {
    let engine: AVAudioEngine
    private let sink: any OutputTapSink
    private let gate: TapGate
    private(set) var removed = false

    fileprivate init(engine: AVAudioEngine, sink: any OutputTapSink, gate: TapGate) {
        self.engine = engine
        self.sink = sink
        self.gate = gate
    }

    func remove() {
        guard !removed else { return }
        removed = true
        gate.open.store(false, ordering: .releasing)
        engine.mainMixerNode.removeTap(onBus: 0)
        sink.finish()
    }
}
