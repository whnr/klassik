import AVFoundation
import Synchronization

extension GaplessEngine {
    /// Stops the output of a paused graph and keeps the graph, so that a start continues where it stopped.
    func pauseOutput() {
        guard let engine = loadState.engine, !loadState.outputPaused, engine.isRunning else { return }
        output.pause(engine)
        loadState.outputPaused = true
    }

    /// Lets the node sound. A paused session keeps it silent; `resume` starts it.
    func sound() throws {
        loadState.started = true
        loadState.starved = false
        if loadState.playing, let node = loadState.node {
            if let wait = soundWait() {
                startLater(node, after: wait)
            } else {
                try start(node)
            }
        }
        report()
    }

    /// How long the first sound still waits for the fade-out and the gap. Nil when it may start now.
    func soundWait() -> Duration? {
        guard let earliestSound = loadState.earliestSound else { return nil }
        let wait = earliestSound - .now
        if wait > .zero { return wait }
        self.loadState.earliestSound = nil
        return nil
    }

    private func startLater(_ node: AVAudioPlayerNode, after wait: Duration) {
        let generation = generation
        loadState.activation?.cancel()
        loadState.activation = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let self, generation == self.generation, !Task.isCancelled, self.loadState.playing else { return }
            do {
                try self.start(node)
                self.report()
            } catch {
                self.onEvent?(.failed(PlaybackFailure(error)))
            }
        }
    }

    var outFrames: Int { Int((fadeOptions.outSeconds * loadState.sampleRate).rounded()) }
    private var inFrames: Int { Int((fadeOptions.inSeconds * loadState.sampleRate).rounded()) }

    /// True while the graph makes sound that a fade-out has to cover.
    /// A stall counts until its fade-out pauses the node, because the node still plays until then.
    var isSounding: Bool {
        guard let node = loadState.node else { return false }
        return loadState.started && node.isPlaying
    }

    /// Starts the node from silence, so a start inside a waveform (a seek, a resume) does not click.
    /// A node that still plays only ramps up again, when a fade-out silenced it: a second start would dip it.
    func start(_ node: AVAudioPlayerNode) throws {
        guard !node.isPlaying else {
            if loadState.silenced { rampUp(from: nil) }
            loadState.pausedAt = nil
            return
        }
        if loadState.outputPaused, let engine = loadState.engine {
            // A start while the output queue still pauses this engine would race that pause.
            guard !output.isBusy else { return startAfterPause(node) }
            try engine.start()
            loadState.outputPaused = false
        }
        if let old = loadState.outgoing {
            crossfade(from: old)
        } else if let waiting = loadState.crossfadeTrigger, !waiting.isFired {
            // A second seek replaced the graph before it sounded: this graph releases the old one.
            loadState.silenced = false
            loadState.fade?.ramp(
                from: 0, to: 1, frames: inFrames, curve: fadeOptions.inCurve, onSignal: true, fires: waiting)
        } else {
            rampUp(from: 0)
        }
        try node.playAudio()
        loadState.pausedAt = nil
    }

    /// Starts the node once the output queue has paused its engine. A pause or a reset cancels the wait.
    private func startAfterPause(_ node: AVAudioPlayerNode) {
        let generation = generation
        loadState.outputStart?.cancel()
        loadState.outputStart = Task { [weak self, output] in
            await output.idle()
            guard let self, generation == self.generation, !Task.isCancelled else { return }
            loadState.outputStart = nil
            do {
                try start(node)
                report()
            } catch {
                onEvent?(.failed(PlaybackFailure(error)))
            }
        }
    }

    private func rampUp(from level: Float?) {
        loadState.halting?.cancel()
        loadState.halting = nil
        loadState.silenced = false
        // A start from silence waits for the first sound: the node can begin to play after the ramp was asked for.
        loadState.fade?.ramp(from: level, to: 1, frames: inFrames, curve: fadeOptions.inCurve, onSignal: level == 0)
    }

    /// The new graph sounds: it fades in with the fade-in curve and length while the old one fades out with the
    /// fade-out curve and length.
    private func crossfade(from old: Outgoing) {
        loadState.outgoing = nil
        loadState.halting?.cancel()
        loadState.halting = nil
        loadState.silenced = false
        // Both ramps start at the first sounding frame of the new position, so the mix never dips or doubles.
        let trigger = FadeTrigger()
        loadState.crossfadeTrigger = trigger
        loadState.fade?.ramp(
            from: 0, to: 1, frames: inFrames, curve: fadeOptions.inCurve, onSignal: true, fires: trigger)
        retire(old.engine, old.fade, sounding: true, rate: old.rate, curve: fadeOptions.outCurve, after: trigger)
    }

    /// Starts the fade-out of the old graph of a crossfade at once, with the fade-out curve and length. A no-op
    /// when the new sound already started it.
    func releaseCrossfade() {
        loadState.crossfadeTrigger?.force()
        loadState.crossfadeTrigger = nil
    }

    /// Fades the parked graph out and stops it. A load that never gets ready must not leave it playing.
    func retireOutgoing() {
        guard let old = loadState.outgoing else { return }
        loadState.outgoing = nil
        retire(old.engine, old.fade, sounding: true, rate: old.rate, curve: fadeOptions.outCurve)
    }

    /// Ramps the sound to silence over `frames`, then runs `body`. A start or a discard cancels the wait.
    /// `delay` holds the ramp back so that it ends with the scheduled audio, and `extra` keeps the node up after
    /// the ramp for the output latency of the device.
    func halt(
        frames: Int, delay: Double = 0, extra: Double = 0.03, then body: @escaping @MainActor () -> Void
    ) {
        loadState.halting?.cancel()
        guard let fade = loadState.fade else { return body() }
        loadState.silenced = true
        let wait = Double(frames) / loadState.sampleRate + extra
        if delay <= 0 { fade.ramp(to: 0, frames: frames, curve: fadeOptions.outCurve) }
        // The render thread runs the ramp, so the sleeps only place it in time.
        loadState.halting = Task {
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                fade.ramp(to: 0, frames: frames, curve: self.fadeOptions.outCurve)
            }
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            loadState.halting = nil
            body()
        }
    }

    /// Stops a replaced engine after its sound faded out, so a skip does not cut the wave. The replaced load is
    /// already invalid, so nothing of it reaches the session. A silent engine stops at once. Returns the seconds
    /// until the engine stops, or 0 when it stopped at once. A tap on the engine stays until the engine has made
    /// the last block of the fade, so that a capture hears the whole fade-out.
    @discardableResult
    func retire(
        _ engine: AVAudioEngine?, _ fade: FadeControl?, sounding: Bool, rate: Double, curve: FadeCurve,
        after trigger: FadeTrigger? = nil
    ) -> Double {
        guard let engine else { return 0 }
        let tap = outputTaps.tap(for: engine)
        guard sounding, let fade else {
            tap?.remove()
            // A stop on the main actor while the output queue still pauses this engine would race that pause.
            if output.isBusy { output.stop(engine) } else { engine.stop() }
            // AVAudioEngine destruction waits for its internal threads. The wait lets the caller drop its
            // references, so that the last release is off the main actor.
            Task.detached { [retired = Box(engine)] in
                try? await Task.sleep(for: .seconds(Self.tapSeconds))
                withExtendedLifetime(retired) {}
            }
            return 0
        }
        // A skip during another fade starts the fade-out from the level that the ramp has reached.
        let frames = Int((fadeOptions.outSeconds * rate).rounded())
        fade.ramp(to: 0, frames: frames, curve: curve, after: trigger)
        let wait = Double(frames) / rate + FadeOptions.stopMargin
        if manualRendering, tap != nil {
            // An offline engine has no clock, so the fade, the margin and the blocks that deliver them render now.
            renderOffline(engine, frames: Int((wait + 3 * Self.tapSeconds) * rate))
        }
        let flush = tap == nil ? 0 : 1.5 * Self.tapSeconds
        // AVAudioEngine destruction waits for its internal threads, so the last release is off the main actor. The
        // stop stays on the main actor: there a new graph activates the session and starts its engine, and a stop on
        // another thread at that moment can fail that start.
        Task.detached { [retired = Box(engine), soundWaitLimit] in
            // The fade-out of a crossfade starts with the new sound, which can be late. A pause, a discard or a
            // second seek of the new graph releases the trigger. A new graph that stays silent is released here
            // after the wait limit, so the old sound fades out and is never cut.
            if let trigger {
                var seen = trigger.restarts
                var limit = ContinuousClock.now + .seconds(soundWaitLimit)
                while !trigger.isFired, ContinuousClock.now < limit {
                    try? await Task.sleep(for: .milliseconds(5))
                    // A load that hands the flag to the next graph restarts the limit.
                    if trigger.restarts != seen {
                        seen = trigger.restarts
                        limit = ContinuousClock.now + .seconds(soundWaitLimit)
                    }
                }
                trigger.force()
            }
            try? await Task.sleep(for: .seconds(wait + flush))
            await MainActor.run {
                tap?.remove()
                retired.value.stop()
            }
        }
        return wait
    }

    /// Watches for a node that runs out of audio before the bytes arrive, and reports the wait.
    func watch(_ generation: Int) {
        guard watchesStarvation else { return }
        loadState.watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.watchInterval)
                guard let self, generation == self.generation else { return }
                self.checkStarvation()
            }
        }
    }

    func checkStarvation() {
        if let played = playedSamples() {
            // The fade must end before the audio does, so the check looks one fade and one watch tick ahead.
            let lead = Int64(outFrames) + Int64(loadState.sampleRate * (Self.watchInterval / .seconds(1)))
            let remaining = loadState.scheduledEnd - played
            if loadState.playing, loadState.started, !loadState.starved, loadState.decoding,
                let node = loadState.node, node.isPlaying, remaining <= lead
            {
                // A pause keeps the next sample in place on the timeline until the refill is ready.
                loadState.starved = true
                let generation = generation
                // The ramp ends with the audio, and the node stops one watch tick after the audio, so the end of
                // the movement is reported before the stop.
                let frames = Int(min(Int64(outFrames), max(remaining, 0)))
                halt(
                    frames: frames, delay: Double(max(remaining, 0) - Int64(frames)) / loadState.sampleRate,
                    extra: Self.watchInterval / .seconds(1)
                ) { [weak self] in
                    guard let self, generation == self.generation, self.loadState.starved else { return }
                    self.loadState.pausedAt = self.playedSamples()
                    node.pause()
                }
            }
            loadState.timeline.prune(before: played)
        }
        report()
    }

    /// Audio that arrives before the node paused ends the stall. A node that still plays sounds that audio at once,
    /// so the fade-out of the stall must not mute it, and the pause must not cut it. Without the start threshold, a
    /// stall that ends again fades out again.
    func endStall() {
        loadState.starved = false
        loadState.halting?.cancel()
        loadState.halting = nil
        if loadState.silenced { rampUp(from: nil) }
        report()
    }
}

/// Pauses and stops engines in order on one queue. `AVAudioEngine.pause()` waits for a system audio thread at the
/// default QoS class, so a pause on the main actor is a priority inversion and a hang risk.
final class OutputSwitch: Sendable {
    private let queue = DispatchQueue(label: "de.whnr.klassik.output", qos: .default)
    private let pending = Atomic<Int>(0)

    /// True while a pause or a stop waits or runs. Then no other thread may start or stop that engine.
    var isBusy: Bool { pending.load(ordering: .acquiring) > 0 }

    func pause(_ engine: AVAudioEngine) { run(engine) { $0.pause() } }

    func stop(_ engine: AVAudioEngine) { run(engine) { $0.stop() } }

    /// Returns when every pause and stop that was queued before has ended.
    func idle() async {
        await withCheckedContinuation { continuation in queue.async { continuation.resume() } }
    }

    private func run(_ engine: AVAudioEngine, _ body: @escaping @Sendable (AVAudioEngine) -> Void) {
        _ = pending.add(1, ordering: .relaxed)
        // The block can hold the last reference, so the engine can also be released here, off the main actor.
        let held = Held(engine)
        queue.async { [self] in
            body(held.engine)
            _ = pending.subtract(1, ordering: .releasing)
        }
    }

    /// Only the output queue uses the engine while this reference holds it.
    private struct Held: @unchecked Sendable {
        let engine: AVAudioEngine
        init(_ engine: AVAudioEngine) { self.engine = engine }
    }
}
