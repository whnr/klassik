import AVFoundation

extension GaplessEngine {
    /// Tests only: renders `frames` of the audio that waits on the graph that plays.
    func render(frames: Int) {
        guard manualRendering, let engine = loadState.engine else { return }
        renderOffline(engine, frames: frames)
        loadState.pumped += Int64(frames)
    }

    /// Renders offline in steps of the engine's largest block. A graph that cannot render has nothing to add.
    func renderOffline(_ engine: AVAudioEngine, frames: Int) {
        let format = engine.manualRenderingFormat
        let capacity = engine.manualRenderingMaximumFrameCount
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var left = frames
        while left > 0 {
            let step = min(left, Int(buffer.frameCapacity))
            // A refused render contributes no further audio to the capture.
            guard (try? engine.renderOffline(AVAudioFrameCount(step), to: buffer)) == .success else { return }
            left -= step
        }
    }

    /// Renders the audio that waits on the node and never more, so a slow decoder cannot put silence in the output.
    func startPump(_ engine: AVAudioEngine, node: AVAudioPlayerNode, generation: Int) {
        let format = engine.manualRenderingFormat
        let capacity = engine.manualRenderingMaximumFrameCount
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        loadState.pump = Task { [weak self] in
            var tail = PumpTail()
            var retry = PumpRetry()
            while !Task.isCancelled {
                guard let self, generation == self.generation else { return }
                let queued = self.loadState.scheduledEnd - (self.playedSamples() ?? 0)
                let waiting = tail.frames(
                    waiting: queued, decoding: self.loadState.decoding, playing: node.isPlaying,
                    block: Int64(buffer.frameCapacity))
                let step = min(waiting, Int64(buffer.frameCapacity))
                let end = self.loadState.pumped + step
                guard node.isPlaying, step > 0, self.loadState.settle.allows(end, at: self.pumpClock()) else {
                    try? await Task.sleep(for: .milliseconds(1))
                    continue
                }
                let frames = AVAudioFrameCount(step)
                let before = engine.manualRenderingSampleTime
                // A render that is not a success would stop the pump with no sign, and the test would see only a
                // timeout.
                let status: AVAudioEngineManualRenderingStatus
                do { status = try engine.renderOffline(frames, to: buffer) } catch {
                    self.onEvent?(.failed(PlaybackFailure(error)))
                    return
                }
                let moved = engine.manualRenderingSampleTime - before
                if status == .cannotDoInCurrentContext {
                    self.refusedPasses.refused += 1
                    if moved > 0 { self.refusedPasses.rendered += 1 }
                }
                switch retry.step(after: status, requested: Int64(frames), moved: moved) {
                case .advance(let rendered):
                    tail.advanced(after: queued)
                    self.loadState.pumped += rendered
                case .retry:
                    try? await Task.sleep(for: .milliseconds(1))
                    continue
                case .fail(let message):
                    self.onEvent?(.failed(.other(message)))
                    return
                }
                await Task.yield()
            }
        }
    }
}

/// The node reports the end of its last buffer on the render pass after it, so one silent block follows the final
/// audio. The block counts as rendered only after a pass that advances: a refused pass must set it up again.
struct PumpTail {
    private var rendered = false

    /// The frames for the next pass: the queued audio, or the silent block when the final audio has played.
    func frames(waiting: Int64, decoding: Bool, playing: Bool, block: Int64) -> Int64 {
        waiting <= 0 && !decoding && !rendered && playing ? block : waiting
    }

    /// Records a pass that advanced. With no queued audio, that pass rendered the silent block.
    mutating func advanced(after waiting: Int64) {
        if waiting <= 0 { rendered = true }
    }
}

/// What the test pump does after one offline render. Apple documents `cannotDoInCurrentContext` as a pass to try
/// again, so a busy render thread does not fail a gapless test. Every other status that is not a success is final.
struct PumpRetry {
    /// The refused passes in a row before the pump gives up, so a graph that never renders still fails the test.
    static let limit = 8

    enum Step: Equatable {
        /// The node played this many frames.
        case advance(Int64)
        case retry
        case fail(String)
    }

    private var refused = 0

    /// `moved` is the change of the engine's render clock in the pass. A refused pass that moved it rendered the
    /// node's audio; a retry of the same frames would render silence after it, and the next buffer would play late.
    mutating func step(after status: AVAudioEngineManualRenderingStatus, requested: Int64, moved: Int64) -> Step {
        switch status {
        case .success:
            refused = 0
            return .advance(requested)
        case .cannotDoInCurrentContext where moved > 0:
            refused = 0
            return .advance(moved)
        case .cannotDoInCurrentContext where refused < Self.limit:
            refused += 1
            return .retry
        case .cannotDoInCurrentContext:
            return .fail("Offline render ended with status \(status.rawValue) after \(Self.limit) retries")
        default:
            return .fail("Offline render ended with status \(status.rawValue)")
        }
    }
}
