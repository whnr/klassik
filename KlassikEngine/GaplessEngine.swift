import AVFoundation

/// Plays the queued recordings back to back, without gaps, on one node timeline.
/// A complete file plays as a segment, or from decoded buffers when it has to sound soon. A track that is still
/// arriving plays from decoded buffers, as soon as the start threshold allows (ADR 0060). Both cut MP3 and M4A
/// encoder delay and padding in decoded sample coordinates.
/// The graph runs at the sample rate and channel count of its first track and never resamples. A track of another
/// format ends the load: the session reloads from it once the track before it has played out.
@MainActor
public final class GaplessEngine: PlaybackEngine {
    public typealias CompletionDelivery = @Sendable (@escaping @MainActor @Sendable () -> Void) -> Void

    /// Each decoded buffer holds this much audio.
    nonisolated static let chunkSeconds = 0.25
    /// The decoded audio that may wait on the node ahead of the render position (ADR 0060).
    nonisolated static let aheadSeconds = 2.0
    /// The most decoded audio on the node: the decoder stops two chunks below `aheadSeconds` and adds one chunk.
    nonisolated static let decodedPeak = aheadSeconds - chunkSeconds
    /// The audio that must wait before a file segment, so that the node reads the file in time. A read takes
    /// milliseconds. A stream that ends on time leaves more than a second here, so its successor plays as a segment.
    nonisolated static let fileReadSeconds = 0.5
    static let watchInterval = Duration.milliseconds(100)
    nonisolated static let offlineRenderFrames: AVAudioFrameCount = 1_024

    public var onEvent: (@MainActor (PlaybackEngineEvent) -> Void)?
    /// True while the graph can play: its engine runs, or a pause stopped its output.
    public var isRunning: Bool {
        loadState.node != nil && (loadState.engine?.isRunning == true || loadState.outputPaused)
    }
    /// True while the graph's output runs, which iOS reads as playing.
    var outputRuns: Bool { loadState.engine?.isRunning == true }
    /// Decoded audio on the node ahead of the render position. It stays below `decodedPeak`.
    var decodedSeconds: Double? {
        guard loadState.started, let played = playedSamples() else { return nil }
        return Double(max(loadState.scheduledEnd - played, 0)) / loadState.sampleRate
    }
    /// Playable audio ahead of the render position (ADR 0060): decoded audio, the buffer that waits off the node,
    /// and the arrived bytes after the decoder's place in the file.
    public var bufferedSeconds: Double? {
        guard let decoded = decodedSeconds else { return nil }
        guard let stream = loadState.stream else { return decoded }
        let encoded = Double(stream.transfer.bufferedBytes(from: loadState.consumed)) * 8 / stream.bitrate
        return decoded + Double(loadState.heldFrames) / loadState.sampleRate + encoded
    }

    public var requestedMovement: Int? { loadState.task == nil ? nil : loadState.requested }

    /// All state that a discard replaces. The generation and retired taps outlive it.
    var loadState = LoadState()

    /// The sample rate that the audio session reported after it activated for this load.
    public var activatedSampleRate: Double? { loadState.activatedSampleRate }
    var pausedAt: Int64? { loadState.pausedAt }
    var earliestSound: ContinuousClock.Instant? { loadState.earliestSound }
    /// The frames that the trim removed in this load, by track. The Playback Lab shows them.
    public var paddingCuts: [Int: PaddingTrim.Cuts] { loadState.paddingCuts }

    struct LoadState {
        var engine: AVAudioEngine?
        var node: AVAudioPlayerNode?
        /// Applies the ReplayGain. The node volume cannot go above 1, so it cannot boost.
        var gain: AVAudioUnitEQ?
        var engineNotifications: PlaybackNotifications?
        /// True while a pause holds the engine's output. iOS shows an app with a running output as playing, and then
        /// sends the next headphone press as Pause.
        var outputPaused = false
        /// A start that waits for the pause of its output to end.
        var outputStart: Task<Void, Never>?
        var task: Task<Void, Never>?
        var watcher: Task<Void, Never>?
        var activation: Task<Void, Never>?
        /// The fade stage of this graph. It ramps the samples before the gain node and the mixer.
        var fade: FadeControl?
        /// The wait for a fade-out to end before the node stops. A start or a discard replaces it.
        var halting: Task<Void, Never>?
        /// True from the start of a fade-out until a start ramps the sound up again.
        var silenced = false
        /// The graph of the old position, which keeps playing in crossfade mode until the new graph can sound.
        var outgoing: Outgoing?
        /// The flag that the old graph of a crossfade waits for. The new graph's first sound sets it. A load that
        /// replaces a graph before it sounds hands the flag to the next graph. A pause, a discard, or a graph that stays
        /// silent past `soundWaitLimit` must not leave the old graph at full level.
        var crossfadeTrigger: FadeTrigger?
        /// Whether the session wants sound. A load that finishes after a pause must stay silent.
        var playing = false
        /// Where each scheduled movement sits on the player's timeline, in samples.
        var timeline = AudioTimeline()
        var sampleRate = 44_100.0
        var format: AVAudioFormat?
        /// The track that needs another graph format. Nothing after the track before it is scheduled.
        var formatBreak: Int?
        /// The last track that played out, so that a format break found late still reports.
        var lastEnded: Int?
        /// The sample rate that the audio session reported after it activated for this load. The system can differ from
        /// the rate that the engine asked for (Apple QA1631), so the host reads the answer here.
        var activatedSampleRate: Double?
        /// A paused node reports no player time, so the position is kept here.
        var pausedAt: Int64?
        /// The end of the scheduled audio on the node timeline.
        var scheduledEnd: Int64 = 0
        /// The first moment at which the new node may play, when a silence-mode load waits for the old fade-out and the
        /// gap. A node that is ready later plays at once. Nil when nothing holds the first sound back.
        var earliestSound: ContinuousClock.Instant?
        /// True once the first sound of this load was allowed.
        var started = false
        /// True while the node waits, paused, for bytes that did not arrive in time.
        var starved = false
        /// True until the last buffer of the load is on the node.
        var decoding = false
        /// The transfer that the engine reads now, and the bitrate that it needs.
        var stream: (transfer: TrackTransfer, bitrate: Double)?
        /// The decoder's place in the file of `stream`.
        var consumed: Int64 = 0
        /// The decoded frames that wait off the node, so that the last buffer of a track carries its end callback.
        var heldFrames: AVAudioFrameCount = 0
        /// The tracks of this load. A queue edit replaces the ones that the load has not asked for yet.
        var songs: [PlaybackTrack] = []
        /// The last track that this load asked a source for.
        var requested = -1
        /// The latest track whose tail the trim cut. The cut suits only the track after it.
        var cutTail: Int?
        /// The open of the track after the one that decodes. A join then needs no open inside the last `aheadSeconds`.
        var opening: (position: Int, id: String, task: Task<PlaybackSource, Error>)?
        var opener: PlaybackFileSource?
        /// The first track of this load. `mayRequest` counts from it.
        var firstIndex = 0
        var reported: PlaybackWait?
        /// Stops the blocked reads of the worker when a load ends.
        var cancelled = CancelFlag()
        var worker: DispatchQueue?
        var pump: Task<Void, Never>?
        var settle = PumpSettle()
        /// The frames that the pump rendered. An offline node has no valid render time, so this is its position.
        var pumped: Int64 = 0
        /// The edges read in this load, by track. A stream leaves no complete file for the next track to read.
        var edges: [Int: PaddingTrim.Input] = [:]
        /// The frames that the trim removed in this load, by track. The Playback Lab shows them.
        var paddingCuts: [Int: PaddingTrim.Cuts] = [:]
    }

    private var decibels: Float = 0
    /// Pauses an output off the main actor.
    let output = OutputSwitch()
    /// The curves, lengths and seek mode of the fades. A change takes effect at the next fade, also on a running
    /// engine.
    public var fadeOptions: FadeOptions

    /// The longest wait of the old graph for the first sound of the new one, in seconds. A crossfade starts only
    /// when the bytes are on the device, so the first sound follows in milliseconds. One second is ten times a slow
    /// cold read plus the decoder start, and a stuck read then holds the old audio for a second at most.
    var soundWaitLimit = 1.0
    /// Tells whether the bytes of a track are on the device already (music cache or download). A crossfade seek
    /// to a track that is not there fades the old audio out at once, because the network sets no time for the new
    /// sound. Nil counts every track as on the device.
    public var isOnDisk: (@MainActor (PlaybackTrack) -> Bool)?

    struct Outgoing {
        let engine: AVAudioEngine
        let fade: FadeControl
        let rate: Double
    }
    /// Completion handlers of an earlier load must not reach the session.
    private(set) var generation = 0
    /// The sample rate of the audio on the engine's graph. It is the rate of the file, never a converted rate.
    public var sourceSampleRate: Double? { loadState.format?.sampleRate }
    public var sourceChannelCount: Int? { loadState.format.map { Int($0.channelCount) } }
    /// What the output end of the graph runs at: the format that the mixer feeds the output node, and the format of
    /// the output hardware. Nil before the first track connects. A host reads it to show where the system converts.
    public var outputFormats: PlaybackOutputFormats? {
        guard let engine = loadState.engine, loadState.format != nil else { return nil }
        let output = engine.outputNode
        let mixer = output.inputFormat(forBus: 0)
        let hardware = output.outputFormat(forBus: 0)
        return PlaybackOutputFormats(
            mixerRate: mixer.sampleRate, mixerChannels: Int(mixer.channelCount),
            hardwareRate: hardware.sampleRate, hardwareChannels: Int(hardware.channelCount))
    }

    /// Where the sound goes and what changes it, or nil before the first track connects. A host reads it to say what
    /// reaches the output.
    public var signalPath: PlaybackSignalPath? {
        guard let outputs = outputFormats, let format = loadState.format else { return nil }
        return PlaybackSignalPath(
            engineRate: format.sampleRate, engineChannels: Int(format.channelCount), outputs: outputs,
            sessionRate: loadState.activatedSampleRate, gainStage: loadState.gain != nil)
    }

    public func useGainStage(_ on: Bool) { gainNode = on }

    let deliverCompletion: CompletionDelivery
    /// Internal so that the app's tests can check which mapper the app passes.
    let failureMapper: any PlaybackFailureMapper
    /// False builds a signal path without the gain node, for a host that applies no ReplayGain. A change takes
    /// effect at the next graph (`useGainStage`).
    private var gainNode: Bool
    private let rendered: (@Sendable (AVReadOnlyAudioPCMBuffer) -> Void)?
    /// Tests only. The engine renders offline and only audio that is already on the node, so the output does not
    /// depend on runner load.
    let manualRendering: Bool
    /// An offline render drains the node at once, so any wait of the decoder looks like a stall. A test that compares
    /// the output sample for sample turns the watch off, so that runner load cannot pause the node.
    let watchesStarvation: Bool
    /// Tests only. An offline engine renders when the test asks (`render`), so that a seek lands at a known frame.
    let renderOnDemand: Bool
    /// Tests only. The time that the pump reads to leave scheduled audio on the node (`PumpSettle`).
    let pumpClock: @MainActor () -> ContinuousClock.Instant
    /// Tests only. Advances the offline player position without asking the system node to render.
    var manualSampleTime: (@MainActor () -> Int64)?
    /// Tests only. Observes the PCM and time passed to the player node.
    var didScheduleBuffer: (@MainActor (AVAudioPCMBuffer, AVAudioTime) -> Void)?
    let outputTaps = OutputTaps()
    /// Offline graphs share a timeline, also across a discard.
    private var graphEpoch = 0.0
    private var offlineClock = 0.0
    /// An offline engine has no output device to play back to, so it reports data as consumed.
    var completionType: AVAudioPlayerNodeCompletionCallbackType {
        manualRendering ? .dataConsumed : .dataPlayedBack
    }
    /// Tests only: the offline passes that the engine refused since it was made, and those of them that still
    /// moved its render clock. A load does not reset them, so a test reads them after the session stopped.
    var refusedPasses = (refused: 0, rendered: 0)

    public init(
        deliverCompletion: @escaping CompletionDelivery = { completion in
            Task { @MainActor in completion() }
        },
        rendered: (@Sendable (AVReadOnlyAudioPCMBuffer) -> Void)? = nil,
        manualRendering: Bool = false,
        failureMapper: any PlaybackFailureMapper = TransferFailureMapper(),
        gainNode: Bool = true,
        fadeSeconds: Double = 0.1,
        watchesStarvation: Bool = true,
        renderOnDemand: Bool = false,
        pumpClock: @escaping @MainActor () -> ContinuousClock.Instant = { .now }
    ) {
        self.pumpClock = pumpClock
        self.renderOnDemand = renderOnDemand
        self.watchesStarvation = watchesStarvation
        fadeOptions = FadeOptions(outSeconds: fadeSeconds, inSeconds: fadeSeconds)
        self.deliverCompletion = deliverCompletion
        self.failureMapper = failureMapper
        self.gainNode = gainNode
        self.rendered = rendered
        self.manualRendering = manualRendering
    }

    public func load(_ songs: [PlaybackTrack], from movement: Int, offset: Double, file: @escaping PlaybackFileSource) {
        // A graph that started but made no sound yet is no place to cross over from. The old graph keeps waiting for
        // the same flag, so that the next graph that sounds releases it.
        let crossfading = fadeOptions.seek == .crossfade && Self.isLocal(songs, movement, isOnDisk)
        let carried = crossfading ? loadState.crossfadeTrigger.flatMap { $0.isFired ? nil : $0 } : nil
        let sounding = isSounding && carried == nil
        if manualRendering {
            offlineClock = max(offlineClock, graphEpoch + Double(loadState.pumped) / loadState.sampleRate)
        }
        registerPendingSink(sounding: sounding)
        // A graph that sounds stays up for a crossfade. A graph that is still silent has nothing to cross over from,
        // so an older graph that waits for the same crossfade stays instead.
        var parked: Outgoing?
        if crossfading, sounding, !loadState.silenced, let engine = loadState.engine, let fade = loadState.fade {
            parked = Outgoing(engine: engine, fade: fade, rate: loadState.sampleRate)
            self.loadState.engine = nil
        } else if crossfading, !sounding {
            parked = loadState.outgoing
            loadState.outgoing = nil
        }
        // The new graph is the one that the old graph waits for now, so its wait limit starts again.
        carried?.restartWait()
        let stopWait = reset(carryingCrossfade: carried != nil)
        loadState.outgoing = parked
        loadState.crossfadeTrigger = carried
        // The load starts at once. Only the first sound waits, so the load time runs inside the fade-out and the gap.
        let delay = fadeOptions.newSoundDelay(stopWait: stopWait)
        // An offline graph is stamped at the time of its first sound, as the tests model it.
        if manualRendering { graphEpoch = offlineClock + delay }
        loadState.earliestSound = delay > 0 ? .now + .seconds(delay) : nil
        loadState.songs = songs
        // The track at the load's start is fixed before the scheduler asks for it.
        loadState.requested = movement
        loadState.playing = true
        let generation = generation
        loadState.worker = DispatchQueue(label: "de.whnr.klassik.decoder", qos: .default)
        loadState.task = Task {
            await schedule(from: movement, offset: offset, file: file, generation: generation)
        }
    }

    @MainActor
    private static func isLocal(
        _ songs: [PlaybackTrack], _ movement: Int, _ check: (@MainActor (PlaybackTrack) -> Bool)?
    ) -> Bool {
        guard let check, songs.indices.contains(movement) else { return true }
        return check(songs[movement])
    }

    public func pause() {
        loadState.playing = false
        loadState.outputStart?.cancel()
        loadState.outputStart = nil
        retireOutgoing()
        releaseCrossfade()
        guard let node = loadState.node, node.isPlaying else {
            loadState.pausedAt = playedSamples()
            loadState.node?.pause()
            pauseOutput()
            return report()
        }
        // The node keeps playing until the fade-out ends, so the stop lands on silence.
        let generation = generation
        halt(frames: outFrames) { [weak self] in
            guard let self, generation == self.generation, !self.loadState.playing else { return }
            self.loadState.pausedAt = self.playedSamples()
            node.pause()
            self.pauseOutput()
        }
        report()
    }

    public func resume() throws {
        loadState.playing = true
        // Before the first sound and during a refill, the scheduler starts the node when enough audio waits.
        guard loadState.started && !loadState.starved, let node = loadState.node else { return report() }
        let generation = generation
        loadState.activation?.cancel()
        loadState.activation = Task {
            do {
                let rate = try await Self.activateSession(preferredRate: loadState.format?.sampleRate)
                try check(generation)
                loadState.activatedSampleRate = rate
                if let wait = soundWait() {
                    try await Task.sleep(for: wait)
                    try check(generation)
                }
                guard loadState.playing else { return }
                try start(node)
            } catch {
                guard generation == self.generation, !Task.isCancelled else { return }
                onEvent?(.failed(PlaybackFailure(error)))
            }
        }
    }

    /// Puts the engine in the state of a load that sounds on this graph, for tests that drive the node without a
    /// decoder.
    func adopt(
        _ engine: AVAudioEngine, _ node: AVAudioPlayerNode, started: Bool, fade: FadeControl? = nil,
        scheduledEnd: Int64 = 0, decoding: Bool = false
    ) {
        loadState.engine = engine
        loadState.node = node
        loadState.started = started
        loadState.fade = fade
        loadState.scheduledEnd = scheduledEnd
        loadState.decoding = decoding
        loadState.playing = true
    }

    public func replace(_ songs: [PlaybackTrack]) -> Bool {
        let fixed = max(loadState.requested + 1, loadState.cutTail.map { $0 + 2 } ?? 0)
        guard loadState.task != nil, songs.count >= fixed,
            songs.prefix(fixed).map(\.id) == loadState.songs.prefix(fixed).map(\.id)
        else { return false }
        loadState.songs = songs
        return true
    }

    public func discard() {
        reset()
        outputTaps.dropPendingSink()
    }

    /// Drops the load and its graph. Returns the seconds that the old sound needs to fade out and stop, or 0 when
    /// it stops at once.
    @discardableResult
    private func reset(carryingCrossfade: Bool = false) -> Double {
        // Invalidate callbacks before stopping: node teardown also calls completion handlers.
        generation += 1
        loadState.cancelled.set()
        loadState.task?.cancel()
        loadState.watcher?.cancel()
        loadState.engineNotifications = nil
        loadState.activation?.cancel()
        loadState.outputStart?.cancel()
        loadState.pump?.cancel()
        loadState.halting?.cancel()
        retireOutgoing()
        // The old graph of a crossfade still waits for a sound. Only the next graph, a pause or a discard ends that.
        if !carryingCrossfade { releaseCrossfade() }
        let stopWait = retire(
            loadState.engine, loadState.fade, sounding: isSounding && !carryingCrossfade,
            rate: loadState.sampleRate, curve: fadeOptions.outCurve)
        loadState.opening?.task.cancel()
        loadState = LoadState()
        return stopWait
    }

    public func setGain(_ decibels: Float) {
        self.decibels = decibels
        loadState.gain?.globalGain = decibels
    }

    public func position(from movement: Int) -> (movement: Int, elapsed: Double)? {
        guard let sample = playedSamples(), let found = loadState.timeline.position(at: sample, from: movement) else {
            return nil
        }
        return (found.movement, Double(found.frame) / loadState.sampleRate)
    }

    /// True once the engine placed audio of the movement on the node timeline. The audio of a movement that
    /// follows a played one already waits on the node when this is true at the end of its predecessor.
    public func hasScheduled(movement: Int) -> Bool {
        loadState.timeline.spans.contains { $0.movement == movement }
    }

    public func duration(of movement: Int) -> Double? {
        loadState.timeline.length(movement).map { Double($0) / loadState.sampleRate }
    }

    /// Asks for `rate` and activates the session. The request is a hint, so the caller reads the rate back.
    nonisolated private static func activateSession(preferredRate: Double? = nil) async throws -> Double {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        // A refused rate leaves the system rate in place, and iOS then converts. That must not stop playback.
        if let preferredRate { try? session.setPreferredSampleRate(preferredRate) }
        guard try await session.activate() else { throw CancellationError() }
        return session.sampleRate
    }

    func playedSamples() -> Int64? {
        if let pausedAt = loadState.pausedAt { return pausedAt }
        if manualRendering { return loadState.engine == nil ? nil : (manualSampleTime?() ?? loadState.pumped) }
        guard loadState.engine?.isRunning == true else { return nil }
        return loadState.node?.playedSampleTime
    }

    // Keep graph references out of the scheduler's async frame. A cancelled source can return after retirement,
    // and its frame must not release the last engine reference on the main actor.
    func buildGraph(generation: Int) {
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        let gain = gainNode ? AVAudioUnitEQ(numberOfBands: 0) : nil
        engine.attach(node)
        if let gain { engine.attach(gain) }
        loadState.engine = engine
        loadState.node = node
        loadState.gain = gain
        gain?.globalGain = decibels
        let observers = PlaybackNotifications()
        observers.observe(.AVAudioEngineConfigurationChange, object: engine) { [weak self] _ in
            // The engine posts from an internal queue; teardown must run after that callback returns.
            Task { @MainActor in
                guard let self, generation == self.generation else { return }
                self.onEvent?(.configurationChanged)
            }
        }
        loadState.engineNotifications = observers
    }

    /// Whether a track fits the graph.
    enum Link {
        case ready
        /// The track has another sample rate or channel count. The load ends before it.
        case other
        case gone
    }

    /// The first track sets the graph: its own sample rate and channel count, never converted by the app. The
    /// session is asked for that rate before the graph connects, so that the output node reads the rate that the
    /// hardware runs at.
    func connect(_ incoming: AVAudioFormat, generation: Int) async throws -> Link {
        guard let engine = loadState.engine, let node = loadState.node else { return .gone }
        if let format = loadState.format {
            return format.sampleRate == incoming.sampleRate && format.channelCount == incoming.channelCount
                ? .ready : .other
        }
        let activatedRate = try await Self.activateSession(preferredRate: incoming.sampleRate)
        try check(generation)
        loadState.activatedSampleRate = activatedRate
        // A pause or a stop on the output queue at the moment that this graph starts can fail the start.
        await output.idle()
        try check(generation)
        loadState.format = incoming
        loadState.sampleRate = incoming.sampleRate
        // The fade stage comes first, so that a ramp covers the samples before any other stage. The last node before
        // the mixer is the gain node, or the fade stage when the host builds no gain node.
        var last: AVAudioNode = node
        if let made = FadeAudioUnit.make() {
            engine.attach(made.stage)
            try engine.connectNode(node, to: made.stage, format: incoming)
            loadState.fade = made.control
            last = made.stage
        }
        if let gain = loadState.gain {
            try engine.connectNode(last, to: gain, format: incoming)
            last = gain
        }
        try engine.connectNode(last, to: engine.mainMixerNode, format: incoming)
        if manualRendering {
            try engine.enableManualRenderingMode(
                .offline, format: incoming, maximumFrameCount: Self.offlineRenderFrames)
        }
        if let rendered {
            try last.installAudioTap(
                onBus: 0, bufferSize: AVAudioFrameCount(incoming.sampleRate * Self.chunkSeconds), format: incoming
            ) { buffer, _ in rendered(buffer) }
        }
        // A Pause can come before the graph connects. Its output then stays stopped, and `start(_:)` runs it.
        if loadState.playing {
            try engine.start()
        } else {
            loadState.outputPaused = true
        }
        installOutputTap()
        if manualRendering && !renderOnDemand { startPump(engine, node: node, generation: generation) }
        return .ready
    }

    /// Copies each block of the final output (after the fade stage, the gain and the mixer, before the hardware) to a
    /// sink, or stops copying with nil. Every graph that makes sound gets its own sink from `source`, so a sink has
    /// one producer, and a graph that is built later gets one too. A retired graph keeps its tap until it has faded
    /// out, so the sink hears the whole fade. The tap runs on the system's tap queue, never on the render thread, and
    /// changes neither the graph nor the format.
    public func setOutputTap(_ source: OutputTapSource?) {
        outputTaps.setSource(source)
        installOutputTap()
    }

    /// The seconds that a retired graph stays up after its fade-out so the tap delivers its last block.
    nonisolated static let tapSeconds = OutputTaps.seconds

    private func registerPendingSink(sounding: Bool) {
        let fadesOut = sounding && loadState.engine != nil && loadState.fade != nil
        let stopWait = fadesOut ? Double(outFrames) / loadState.sampleRate + FadeOptions.stopMargin : 0
        let delay = fadeOptions.newSoundDelay(stopWait: stopWait)
        outputTaps.register(start: manualRendering ? offlineClock + delay : nil)
    }

    private func installOutputTap() {
        guard let engine = loadState.engine, loadState.format != nil, engine.isRunning else { return }
        outputTaps.install(on: engine, offline: manualRendering, epoch: graphEpoch, pumped: loadState.pumped)
    }

    /// The track at `position` needs another graph format. Nothing after the track before it is scheduled, so that
    /// track plays to its last sample. Then the engine reports the break and the session reloads from `position`.
    func breakFormat(at position: Int) {
        loadState.formatBreak = position
        loadState.decoding = false
        loadState.opening?.task.cancel()
        loadState.opening = nil
        reportFormatBreak()
    }

    func reportFormatBreak() {
        guard let formatBreak = loadState.formatBreak, loadState.lastEnded == formatBreak - 1 else { return }
        self.loadState.formatBreak = nil
        onEvent?(.formatChanged(formatBreak))
    }

    /// A host can select a smaller range for an experiment without changing the engine's default metadata path.
    public var fileRange: ((URL, Range<Int64>) -> Range<Int64>)?

    /// Nil leaves every frame. The Lab's `fileRange` wins over it for a complete file.
    var paddingTrim: PaddingTrimHooks?
    /// The scans of complete files, so that each file is read once.
    var paddingInputs: [URL: PaddingTrim.Input] = [:]

    public func usePaddingTrim(_ hooks: PaddingTrimHooks?) {
        paddingTrim = hooks
    }

    /// Tells the session whether the listener waits, and whether the connection is the reason.
    func report() {
        var wait: PlaybackWait?
        if loadState.playing && (!loadState.started || loadState.starved) {
            let slow = loadState.stream.map { $0.transfer.isSlow(below: $0.bitrate) } ?? false
            wait = PlaybackWait(kind: loadState.started ? .resume : .start, slow: slow)
        }
        guard wait != loadState.reported else { return }
        loadState.reported = wait
        onEvent?(.waiting(wait))
    }

    /// The decoder and its buffers cross to the main actor here. Only one queue uses each at a time.
    struct Box<Value>: @unchecked Sendable {
        var value: Value
        init(_ value: Value) { self.value = value }
    }
}
