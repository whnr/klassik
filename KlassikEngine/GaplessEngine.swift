import AVFoundation
import Synchronization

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

    // Temporary measurement hooks for the draft probe.
    var probeEnqueue: ((Int, Range<Int64>, Range<Int64>, Int64, UInt64, UInt64, [Float]?) -> Void)?
    var probeRender: FadeControl.ProbeRender?
    /// The node time minus the player time. Before the first render the node can report a time that holds neither a
    /// sample time nor a host time, and `playerTime(forNodeTime:)` raises an exception for it. An offline node never
    /// has a valid time.
    var probeClock: Int64? {
        guard !manualRendering, engine?.isRunning == true, let node, node.isPlaying,
            let time = node.lastRenderTime, time.isSampleTimeValid,
            let player = node.playerTime(forNodeTime: time), player.isSampleTimeValid
        else { return nil }
        return time.sampleTime - player.sampleTime
    }

    public var onEvent: (@MainActor (PlaybackEngineEvent) -> Void)?
    /// True while the graph can play: its engine runs, or a pause stopped its output.
    public var isRunning: Bool { node != nil && (engine?.isRunning == true || outputPaused) }
    /// True while the graph's output runs, which iOS reads as playing.
    var outputRuns: Bool { engine?.isRunning == true }
    /// Decoded audio on the node ahead of the render position. It stays below `decodedPeak`.
    var decodedSeconds: Double? {
        guard started, let played = playedSamples() else { return nil }
        return Double(max(scheduledEnd - played, 0)) / sampleRate
    }
    /// Playable audio ahead of the render position (ADR 0060): decoded audio, the buffer that waits off the node,
    /// and the arrived bytes after the decoder's place in the file.
    public var bufferedSeconds: Double? {
        guard let decoded = decodedSeconds else { return nil }
        guard let stream else { return decoded }
        let encoded = Double(stream.transfer.bufferedBytes(from: consumed)) * 8 / stream.bitrate
        return decoded + Double(heldFrames) / sampleRate + encoded
    }

    public var requestedMovement: Int? { task == nil ? nil : requested }

    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    /// Applies the ReplayGain. The node volume cannot go above 1, so it cannot boost.
    private var gain: AVAudioUnitEQ?
    private var decibels: Float = 0
    private var engineNotifications: PlaybackNotifications?
    /// True while a pause holds the engine's output. iOS shows an app with a running output as playing, and then
    /// sends the next headphone press as Pause.
    private var outputPaused = false
    /// Pauses an output off the main actor.
    private let output = OutputSwitch()
    /// A start that waits for the pause of its output to end.
    private var outputStart: Task<Void, Never>?
    private var task: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    private var activation: Task<Void, Never>?
    /// The fade stage of this graph. It ramps the samples before the gain node and the mixer.
    private var fade: FadeControl?
    /// The wait for a fade-out to end before the node stops. A start or a discard replaces it.
    private var halting: Task<Void, Never>?
    /// True from the start of a fade-out until a start ramps the sound up again.
    private var silenced = false
    /// The curves, lengths and seek mode of the fades. A change takes effect at the next fade, also on a running
    /// engine.
    public var fadeOptions: FadeOptions
    /// The graph of the old position, which keeps playing after a load in crossfade mode until the new graph can sound.
    private var outgoing: Outgoing?

    /// The flag that the old graph of a crossfade waits for. The new graph's first sound sets it. A load that
    /// replaces a graph before it sounds hands the flag to the next graph. A pause, a discard, or a graph that stays
    /// silent past `soundWaitLimit` must not leave the old graph at full level.
    private var crossfadeTrigger: FadeTrigger?
    /// The longest wait of the old graph for the first sound of the new one, in seconds. A crossfade starts only
    /// when the bytes are on the device, so the first sound follows in milliseconds. One second is ten times a slow
    /// cold read plus the decoder start, and a stuck read then holds the old audio for a second at most.
    var soundWaitLimit = 1.0
    /// Tells whether the bytes of a track are on the device already (music cache or download). A crossfade seek
    /// to a track that is not there fades the old audio out at once, because the network sets no time for the new
    /// sound. Nil counts every track as on the device.
    public var isOnDisk: (@MainActor (PlaybackTrack) -> Bool)?

    private struct Outgoing {
        let engine: AVAudioEngine
        let fade: FadeControl
        let rate: Double
    }
    /// Completion handlers of an earlier load must not reach the session.
    private var generation = 0
    /// Whether the session wants sound. A load that finishes after a pause must stay silent.
    private var playing = false
    /// Where each scheduled movement sits on the player's timeline, in samples.
    private var timeline = AudioTimeline()
    private var sampleRate = 44_100.0
    private var format: AVAudioFormat?
    /// The track that needs another graph format than the one that plays. Nothing after the track before it is scheduled.
    private var formatBreak: Int?
    /// The last track that played out, so that a format break found late still reports.
    private var lastEnded: Int?
    /// The sample rate that the audio session reported after it activated for this load. The system can differ from
    /// the rate that the engine asked for (Apple QA1631), so the host reads the answer here.
    public private(set) var activatedSampleRate: Double?
    /// The sample rate of the audio on the engine's graph. It is the rate of the file, never a converted rate.
    public var sourceSampleRate: Double? { format?.sampleRate }
    public var sourceChannelCount: Int? { format.map { Int($0.channelCount) } }
    /// What the output end of the graph runs at: the format that the mixer feeds the output node, and the format of
    /// the output hardware. Nil before the first track connects. A host reads it to show where the system converts.
    public var outputFormats: PlaybackOutputFormats? {
        guard let engine, format != nil else { return nil }
        let output = engine.outputNode
        let mixer = output.inputFormat(forBus: 0)
        let hardware = output.outputFormat(forBus: 0)
        return PlaybackOutputFormats(
            mixerRate: mixer.sampleRate, mixerChannels: Int(mixer.channelCount),
            hardwareRate: hardware.sampleRate, hardwareChannels: Int(hardware.channelCount))
    }

    /// Where the sound goes and what changes it, or nil before the first track connects. A host reads it to say what
    /// reaches the output (sz-u8f4).
    public var signalPath: PlaybackSignalPath? {
        guard let outputs = outputFormats, let format else { return nil }
        return PlaybackSignalPath(
            engineRate: format.sampleRate, engineChannels: Int(format.channelCount), outputs: outputs,
            sessionRate: activatedSampleRate, gainStage: gain != nil)
    }

    public func useGainStage(_ on: Bool) { gainNode = on }

    /// A paused node reports no player time, so the position is kept here.
    private(set) var pausedAt: Int64?
    /// The end of the scheduled audio on the node timeline.
    private var scheduledEnd: Int64 = 0
    /// The first moment at which the new node may play, when a silence-mode load waits for the old fade-out and the
    /// gap. A node that is ready later plays at once. Nil when nothing holds the first sound back.
    private(set) var earliestSound: ContinuousClock.Instant?
    /// True once the first sound of this load was allowed.
    private var started = false
    /// True while the node waits, paused, for bytes that did not arrive in time.
    private var starved = false
    /// True until the last buffer of the load is on the node.
    private var decoding = false
    /// The transfer that the engine reads now, and the bitrate that it needs.
    private var stream: (transfer: TrackTransfer, bitrate: Double)?
    /// The decoder's place in the file of `stream`.
    private var consumed: Int64 = 0
    /// The decoded frames that wait off the node, so that the last buffer of a track carries its end callback.
    private var heldFrames: AVAudioFrameCount = 0
    /// The tracks of this load. A queue edit replaces the ones that the load has not asked for yet.
    private var songs: [PlaybackTrack] = []
    /// The last track that this load asked a source for.
    private var requested = -1
    /// The latest track whose tail the trim cut. The cut suits only the track after it.
    private var cutTail: Int?
    /// The open of the track after the one that decodes. A join then needs no open inside the last `aheadSeconds`.
    private var opening: (position: Int, id: String, task: Task<PlaybackSource, Error>)?
    private var opener: PlaybackFileSource?
    /// The first track of this load. `mayRequest` counts from it.
    private var firstIndex = 0
    private var reported: PlaybackWait?
    /// Stops the blocked reads of the worker when a load ends.
    private var cancelled = CancelFlag()
    private var worker: DispatchQueue?
    private let deliverCompletion: CompletionDelivery
    /// Internal so that the app's tests can check which mapper the app passes.
    let failureMapper: any PlaybackFailureMapper
    /// False builds a signal path without the gain node, for a host that applies no ReplayGain. A change takes
    /// effect at the next graph (`useGainStage`).
    private var gainNode: Bool
    private let rendered: (@Sendable (AVReadOnlyAudioPCMBuffer) -> Void)?
    /// Tests only. The engine renders offline and only audio that is already on the node, so the output does not
    /// depend on runner load.
    private let manualRendering: Bool
    /// An offline render drains the node at once, so any wait of the decoder looks like a stall. A test that compares
    /// the output sample for sample turns the watch off, so that runner load cannot pause the node.
    private let watchesStarvation: Bool
    private var pump: Task<Void, Never>?
    /// Tests only. An offline engine renders when the test asks (`render`), so that a seek lands at a known frame.
    private let renderOnDemand: Bool
    private var outputTapSource: OutputTapSource?
    /// The sink of the graph that a load builds. It exists from the load on, so that a capture holds back the time
    /// that this graph can still add to, also while the old graph fades out.
    private var pendingSink: (any OutputTapSink)?
    /// The taps of the graphs that make sound: the graph that plays, and a retired graph until it has faded out and
    /// the tap has delivered the end of the fade.
    private var taps: [GraphTap] = []
    /// Tests only. The offline timeline: where the graph that loads next starts, and the latest frame that any graph
    /// rendered. A real engine stamps its blocks with the host clock instead.
    private var graphEpoch = 0.0
    private var offlineClock = 0.0
    /// An offline engine has no output device to play back to, so it reports data as consumed.
    private var completionType: AVAudioPlayerNodeCompletionCallbackType {
        manualRendering ? .dataConsumed : .dataPlayedBack
    }
    /// The frames that the pump rendered. An offline node has no valid render time, so this is its position.
    private var pumped: Int64 = 0
    /// Tests only: the offline passes that the engine refused since it was made, and those of them that still
    /// moved its render clock. A load does not reset them, so a test reads them after the session stopped.
    private(set) var refusedPasses = (refused: 0, rendered: 0)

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
        renderOnDemand: Bool = false
    ) {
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
        let carried = crossfading ? crossfadeTrigger.flatMap { $0.isFired ? nil : $0 } : nil
        let sounding = isSounding && carried == nil
        if manualRendering { offlineClock = max(offlineClock, graphEpoch + Double(pumped) / sampleRate) }
        registerPendingSink(sounding: sounding)
        // A graph that sounds stays up for a crossfade. A graph that is still silent has nothing to cross over from,
        // so an older graph that waits for the same crossfade stays instead.
        var parked: Outgoing?
        if crossfading, sounding, !silenced, let engine, let fade {
            parked = Outgoing(engine: engine, fade: fade, rate: sampleRate)
            self.engine = nil
        } else if crossfading, !sounding {
            parked = outgoing
            outgoing = nil
        }
        // The new graph is the one that the old graph waits for now, so its wait limit starts again.
        carried?.restartWait()
        let stopWait = reset(carryingCrossfade: carried != nil)
        outgoing = parked
        crossfadeTrigger = carried
        // The load starts at once. Only the first sound waits, so the load time runs inside the fade-out and the gap.
        let delay = fadeOptions.newSoundDelay(stopWait: stopWait)
        // An offline graph is stamped at the time of its first sound, as the tests model it.
        if manualRendering { graphEpoch = offlineClock + delay }
        earliestSound = delay > 0 ? .now + .seconds(delay) : nil
        self.songs = songs
        // The track at the load's start is fixed before the scheduler asks for it.
        requested = movement
        playing = true
        let generation = generation
        cancelled = CancelFlag()
        worker = DispatchQueue(label: "de.whnr.klassik.decoder", qos: .default)
        task = Task {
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
        playing = false
        outputStart?.cancel()
        outputStart = nil
        retireOutgoing()
        releaseCrossfade()
        guard let node, node.isPlaying else {
            pausedAt = playedSamples()
            node?.pause()
            pauseOutput()
            return report()
        }
        // The node keeps playing until the fade-out ends, so the stop lands on silence.
        let generation = generation
        halt(frames: outFrames) { [weak self] in
            guard let self, generation == self.generation, !self.playing else { return }
            self.pausedAt = self.playedSamples()
            node.pause()
            self.pauseOutput()
        }
        report()
    }

    /// Stops the output of a paused graph and keeps the graph, so that a start continues where it stopped.
    private func pauseOutput() {
        guard let engine, !outputPaused, engine.isRunning else { return }
        output.pause(engine)
        outputPaused = true
    }

    public func resume() throws {
        playing = true
        // Before the first sound and during a refill, the scheduler starts the node when enough audio waits.
        guard started && !starved, let node else { return report() }
        let generation = generation
        activation?.cancel()
        activation = Task {
            do {
                activatedSampleRate = try await Self.activateSession(preferredRate: format?.sampleRate)
                try check(generation)
                if let wait = soundWait() {
                    try await Task.sleep(for: wait)
                    try check(generation)
                }
                guard playing else { return }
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
        self.engine = engine
        self.node = node
        self.started = started
        self.fade = fade
        self.scheduledEnd = scheduledEnd
        self.decoding = decoding
        playing = true
    }

    public func replace(_ songs: [PlaybackTrack]) -> Bool {
        let fixed = max(requested + 1, cutTail.map { $0 + 2 } ?? 0)
        guard task != nil, songs.count >= fixed, songs.prefix(fixed).map(\.id) == self.songs.prefix(fixed).map(\.id)
        else { return false }
        self.songs = songs
        return true
    }

    public func discard() {
        reset()
        dropPendingSink()
    }

    /// Drops the load and its graph. Returns the seconds that the old sound needs to fade out and stop, or 0 when
    /// it stops at once.
    @discardableResult
    private func reset(carryingCrossfade: Bool = false) -> Double {
        // Invalidate callbacks before stopping: node teardown also calls completion handlers.
        generation += 1
        cancelled.set()
        worker = nil
        task?.cancel()
        task = nil
        watcher?.cancel()
        watcher = nil
        engineNotifications = nil
        activation?.cancel()
        activation = nil
        outputStart?.cancel()
        outputStart = nil
        pump?.cancel()
        pump = nil
        pumped = 0
        halting?.cancel()
        halting = nil
        retireOutgoing()
        // The old graph of a crossfade still waits for a sound. Only the next graph, a pause or a discard ends that.
        if !carryingCrossfade { releaseCrossfade() }
        let stopWait = retire(
            engine, fade, sounding: isSounding && !carryingCrossfade, rate: sampleRate, curve: fadeOptions.outCurve)
        fade = nil
        silenced = false
        earliestSound = nil
        engine = nil
        node = nil
        gain = nil
        format = nil
        pausedAt = nil
        outputPaused = false
        timeline = AudioTimeline()
        formatBreak = nil
        lastEnded = nil
        activatedSampleRate = nil
        scheduledEnd = 0
        started = false
        starved = false
        decoding = false
        stream = nil
        consumed = 0
        heldFrames = 0
        songs = []
        requested = -1
        cutTail = nil
        opening?.task.cancel()
        opening = nil
        opener = nil
        edges = [:]
        paddingCuts = [:]
        reported = nil
        playing = false
        return stopWait
    }

    public func setGain(_ decibels: Float) {
        self.decibels = decibels
        gain?.globalGain = decibels
    }

    public func position(from movement: Int) -> (movement: Int, elapsed: Double)? {
        guard let sample = playedSamples(), let found = timeline.position(at: sample, from: movement) else {
            return nil
        }
        return (found.movement, Double(found.frame) / sampleRate)
    }

    /// True once the engine placed audio of the movement on the node timeline. The audio of a movement that
    /// follows a played one already waits on the node when this is true at the end of its predecessor.
    public func hasScheduled(movement: Int) -> Bool {
        timeline.spans.contains { $0.movement == movement }
    }

    public func duration(of movement: Int) -> Double? {
        timeline.length(movement).map { Double($0) / sampleRate }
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

    private func playedSamples() -> Int64? {
        if let pausedAt { return pausedAt }
        if manualRendering { return engine == nil ? nil : pumped }
        guard engine?.isRunning == true, let node, let time = node.lastRenderTime,
            time.isSampleTimeValid || time.isHostTimeValid,
            let playerTime = node.playerTime(forNodeTime: time)
        else {
            return nil
        }
        return playerTime.sampleTime
    }

    // Keep graph references out of the scheduler's async frame. A cancelled source can return after retirement,
    // and its frame must not release the last engine reference on the main actor.
    private func buildGraph(generation: Int) {
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        let gain = gainNode ? AVAudioUnitEQ(numberOfBands: 0) : nil
        engine.attach(node)
        if let gain { engine.attach(gain) }
        self.engine = engine
        self.node = node
        self.gain = gain
        gain?.globalGain = decibels
        let observers = PlaybackNotifications()
        observers.observe(.AVAudioEngineConfigurationChange, object: engine) { [weak self] _ in
            // The engine posts from an internal queue; teardown must run after that callback returns.
            Task { @MainActor in
                guard let self, generation == self.generation else { return }
                self.onEvent?(.configurationChanged)
            }
        }
        engineNotifications = observers
    }

    private func schedule(
        from index: Int, offset: Double, file source: @escaping PlaybackFileSource, generation: Int
    ) async {
        // A `discard()` can run between `load` and the start of this task. Then no state may change.
        guard generation == self.generation, !Task.isCancelled else { return }
        buildGraph(generation: generation)
        decoding = true
        opener = source
        firstIndex = index
        watch(generation)
        do {
            var position = index
            while true {
                // After the last track, the load waits for a queue edit.
                while !mayRequest(position, from: index) {
                    if position >= songs.count { decoding = false }
                    try await Task.sleep(for: Self.watchInterval)
                    try check(generation)
                }
                decoding = true
                requested = position
                let song = songs[position]
                if let refused = song.unsupportedFormat { throw PlaybackFailure.unsupportedFormat(refused) }
                let seconds = position == index ? offset : 0
                report()
                let track: PlaybackSource
                if let opening, opening.position == position, opening.id == song.id {
                    self.opening = nil
                    track = try await opening.task.value
                } else {
                    opening?.task.cancel()
                    opening = nil
                    track = try await source(song)
                }
                try check(generation)
                switch track {
                case .file(let url):
                    guard try await scheduleFile(url, position: position, offset: seconds, generation: generation)
                    else {
                        return
                    }
                case .stream(let transfer):
                    guard
                        try await scheduleStream(
                            transfer, song: song, position: position, offset: seconds, generation: generation)
                    else { return }
                }
                onEvent?(.scheduled(position))
                position += 1
            }
        } catch {
            opening?.task.cancel()
            opening = nil
            guard generation == self.generation, !Task.isCancelled else { return }
            decoding = false
            // A successor's failure must not discard the audio before it. Wait for its played-back completion.
            do {
                while requested > index, (lastEnded ?? (index - 1)) < requested - 1 {
                    try check(generation)
                    try await Task.sleep(for: Self.watchInterval)
                }
            } catch { return }
            guard generation == self.generation, !Task.isCancelled else { return }
            // A load that fails leaves no new graph to cross over to, so the parked one must not keep playing.
            retireOutgoing()
            if let failure = failureMapper.serverFailure(for: error) {
                onEvent?(.serverFailed(failure))
            } else {
                onEvent?(.failed(PlaybackFailure(error)))
            }
        }
    }

    /// Only the audible track and its immediate successor may request playback bytes.
    private func mayRequest(_ position: Int, from index: Int) -> Bool {
        playing && position < songs.count && (position <= index + 1 || audibleMovement() >= position - 1)
    }

    /// Opens the next track while this one still decodes, once this one has filled its lookahead. The open of a
    /// recording can take longer than the audio that waits on the node, and a dry node is a gap in a continuous join.
    /// The same `mayRequest` rule applies, so only the audible track's successor ever opens. `decoded` counts the
    /// frames that the decoder produced and the frames that the arrived bytes still hold: a decoder reads a whole
    /// chunk, so it can wait for bytes that the lookahead does not need yet.
    private func openNext(after position: Int, decoded: Int64, ahead: Int64) {
        let next = position + 1
        guard decoded >= ahead, opening?.position != next, mayRequest(next, from: firstIndex),
            let opener, songs.indices.contains(next)
        else { return }
        let song = songs[next]
        opening = (next, song.id, Task { try await opener(song) })
    }

    /// The frames that the bytes after the decoder's place hold, at the bitrate of the stream.
    private func arrivedFrames(_ transfer: TrackTransfer, rate: Double) -> Int64 {
        guard let stream, stream.bitrate > 0 else { return 0 }
        return Int64(Double(transfer.bufferedBytes(from: consumed)) * 8 / stream.bitrate * rate)
    }

    private func audibleMovement() -> Int {
        let sample = playedSamples() ?? 0
        return timeline.position(at: sample, from: 0)?.movement ?? -1
    }

    private func check(_ generation: Int) throws {
        guard generation == self.generation, !Task.isCancelled else { throw CancellationError() }
    }

    /// Whether a track fits the graph.
    private enum Link {
        case ready
        /// The track has another sample rate or channel count. The load ends before it.
        case other
        case gone
    }

    /// The first track sets the graph: its own sample rate and channel count, never converted by the app. The
    /// session is asked for that rate before the graph connects, so that the output node reads the rate that the
    /// hardware runs at (sz-u8f4).
    private func connect(_ incoming: AVAudioFormat, generation: Int) async throws -> Link {
        guard let engine, let node else { return .gone }
        if let format {
            return format.sampleRate == incoming.sampleRate && format.channelCount == incoming.channelCount
                ? .ready : .other
        }
        activatedSampleRate = try await Self.activateSession(preferredRate: incoming.sampleRate)
        // A pause or a stop on the output queue at the moment that this graph starts can fail the start.
        await output.idle()
        try check(generation)
        format = incoming
        sampleRate = incoming.sampleRate
        // The fade stage comes first, so that a ramp covers the samples before any other stage. The last node before
        // the mixer is the gain node, or the fade stage when the host builds no gain node.
        var last: AVAudioNode = node
        if let made = FadeAudioUnit.make() {
            engine.attach(made.stage)
            try engine.connectNode(node, to: made.stage, format: incoming)
            fade = made.control
            if !manualRendering { made.control.probeRender = probeRender }
            last = made.stage
        }
        if let gain {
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
        if playing {
            try engine.start()
        } else {
            outputPaused = true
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
        for tap in taps { tap.remove() }
        taps = []
        dropPendingSink()
        outputTapSource = source
        installOutputTap()
    }

    nonisolated private static func hostSeconds() -> Double {
        AVAudioTime.seconds(forHostTime: mach_absolute_time())
    }

    /// The sink of the graph that this load builds. A real graph is built at once and its tap can deliver from the
    /// install on, so the sink starts now; only its first sound waits. An offline graph starts at the time of its
    /// first sound.
    private func registerPendingSink(sounding: Bool) {
        dropPendingSink()
        guard let source = outputTapSource else { return }
        let fadesOut = sounding && engine != nil && fade != nil
        let stopWait = fadesOut ? Double(outFrames) / sampleRate + FadeOptions.stopMargin : 0
        let delay = fadeOptions.newSoundDelay(stopWait: stopWait)
        pendingSink = source(manualRendering ? offlineClock + delay : Self.hostSeconds())
    }

    private func dropPendingSink() {
        pendingSink?.finish()
        pendingSink = nil
    }

    /// The seconds that a retired graph stays up after its fade-out, so that the tap delivers the last block.
    nonisolated static let tapSeconds = 0.1

    private func installOutputTap() {
        guard let source = outputTapSource, let engine, format != nil, engine.isRunning else { return }
        guard !taps.contains(where: { $0.engine === engine }) else { return }
        let mixer = engine.mainMixerNode
        let tapFormat = mixer.outputFormat(forBus: 0)
        guard tapFormat.sampleRate > 0 else { return }
        let rate = tapFormat.sampleRate
        let start = manualRendering ? graphEpoch + Double(pumped) / rate : Self.hostSeconds()
        let sink = pendingSink ?? source(start)
        pendingSink = nil
        let gate = TapGate()
        let stamper = TapStamper(offline: manualRendering, start: start, rate: rate)
        do {
            try mixer.installAudioTap(
                onBus: 0, bufferSize: AVAudioFrameCount((rate * Self.tapSeconds).rounded()), format: tapFormat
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

    /// Tests only: renders `frames` of the audio that waits on the graph that plays.
    func render(frames: Int) {
        guard manualRendering, let engine else { return }
        renderOffline(engine, frames: frames)
        pumped += Int64(frames)
    }

    /// Renders offline in steps of the engine's largest block. A graph that cannot render has nothing to add.
    private func renderOffline(_ engine: AVAudioEngine, frames: Int) {
        let format = engine.manualRenderingFormat
        let capacity = engine.manualRenderingMaximumFrameCount
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var left = frames
        while left > 0 {
            let step = min(left, Int(buffer.frameCapacity))
            let before = engine.manualRenderingSampleTime
            let time = DispatchTime.now().uptimeNanoseconds
            let status = try? engine.renderOffline(AVAudioFrameCount(step), to: buffer)
            traceRender(engine, buffer, start: before, time: time, status: status)
            guard status == .success else { return }
            left -= step
        }
    }

    /// A refused pass can leave the samples of the pass before it in the buffer, so only frames that moved the render
    /// clock count.
    private func traceRender(
        _ engine: AVAudioEngine, _ buffer: AVAudioPCMBuffer, start: Int64, time: UInt64,
        status: AVAudioEngineManualRenderingStatus?
    ) {
        guard let probeRender else { return }
        let moved = max(engine.manualRenderingSampleTime - start, 0)
        let frames = min(Int64(buffer.frameLength), moved)
        let code = Int32(status?.rawValue ?? -1)
        guard let channel = buffer.floatChannelData?[0] else { return probeRender(start, time, code, nil, 0) }
        probeRender(start, time, code, UnsafePointer(channel), Int(frames))
    }

    /// The track at `position` needs another graph format. Nothing after the track before it is scheduled, so that
    /// track plays to its last sample. Then the engine reports the break and the session reloads from `position`.
    private func breakFormat(at position: Int) {
        formatBreak = position
        decoding = false
        opening?.task.cancel()
        opening = nil
        reportFormatBreak()
    }

    private func reportFormatBreak() {
        guard let formatBreak, lastEnded == formatBreak - 1 else { return }
        self.formatBreak = nil
        onEvent?(.formatChanged(formatBreak))
    }

    /// Renders the audio that waits on the node and never more, so a slow decoder cannot put silence in the output.
    private func startPump(_ engine: AVAudioEngine, node: AVAudioPlayerNode, generation: Int) {
        let format = engine.manualRenderingFormat
        let capacity = engine.manualRenderingMaximumFrameCount
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        pump = Task { [weak self] in
            var tail = PumpTail()
            var retry = PumpRetry()
            while !Task.isCancelled {
                guard let self, generation == self.generation else { return }
                let queued = self.scheduledEnd - (self.playedSamples() ?? 0)
                let waiting = tail.frames(
                    waiting: queued, decoding: self.decoding, playing: node.isPlaying,
                    block: Int64(buffer.frameCapacity))
                guard node.isPlaying, waiting > 0 else {
                    try? await Task.sleep(for: .milliseconds(1))
                    continue
                }
                let frames = AVAudioFrameCount(min(waiting, Int64(buffer.frameCapacity)))
                let before = engine.manualRenderingSampleTime
                // A render that is not a success would stop the pump with no sign, and the test would see only a
                // timeout.
                let status: AVAudioEngineManualRenderingStatus
                let time = DispatchTime.now().uptimeNanoseconds
                do { status = try engine.renderOffline(frames, to: buffer) } catch {
                    self.traceRender(engine, buffer, start: before, time: time, status: nil)
                    self.onEvent?(.failed(PlaybackFailure(error)))
                    return
                }
                self.traceRender(engine, buffer, start: before, time: time, status: status)
                let moved = engine.manualRenderingSampleTime - before
                if status == .cannotDoInCurrentContext {
                    self.refusedPasses.refused += 1
                    if moved > 0 { self.refusedPasses.rendered += 1 }
                }
                switch retry.step(after: status, requested: Int64(frames), moved: moved) {
                case .advance(let rendered):
                    tail.advanced(after: queued)
                    self.pumped += rendered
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

    /// A host can select a smaller range for an experiment without changing the engine's default metadata path.
    public var fileRange: ((URL, Range<Int64>) -> Range<Int64>)?

    /// Nil leaves every frame. The Lab's `fileRange` wins over it for a complete file.
    private var paddingTrim: PaddingTrimHooks?
    /// The scans of complete files, so that each file is read once.
    private var paddingInputs: [URL: PaddingTrim.Input] = [:]

    public func usePaddingTrim(_ hooks: PaddingTrimHooks?) {
        paddingTrim = hooks
    }

    /// The edges that the trim read in this load, by track. A stream leaves no complete file for the next track to read.
    private var edges: [Int: PaddingTrim.Input] = [:]
    /// The frames that the trim removed in this load, by track. The Playback Lab shows them.
    public private(set) var paddingCuts: [Int: PaddingTrim.Cuts] = [:]

    /// The track after `position` when its join may lose padding.
    private func joinedSuccessor(of position: Int) -> PlaybackTrack? {
        guard let hooks = paddingTrim, songs.indices.contains(position), songs.indices.contains(position + 1),
            hooks.joins(songs[position], songs[position + 1])
        else { return nil }
        return songs[position + 1]
    }

    /// A successor that still arrives. Only an MP3 can join one that the trim cuts.
    private func streamedNeighbour(_ track: PlaybackTrack?) -> PaddingTrim.Neighbour {
        track.map { GaplessGate.Format(suffix: $0.suffix ?? "") == .mp3 } == true ? .streamed : .none
    }

    /// The edges of the track before `position`, when this load read them and the host joins the two tracks.
    private func playedNeighbour(of position: Int) -> PaddingTrim.Neighbour {
        guard position > 0, joinedSuccessor(of: position - 1) != nil, let edge = edges[position - 1] else {
            return .none
        }
        return .known(edge)
    }

    /// Reads the edges of a complete file once, or returns nil when it cannot be read.
    private func inspect(_ file: URL, _ track: PlaybackTrack) async -> PaddingTrim.Input? {
        if let known = paddingInputs[file] { return known }
        let suffix = track.suffix ?? file.pathExtension
        // Not on the decoder's worker queue: a stream read there may wait for bytes.
        let scan = Task.detached { try PaddingTrim.inspect(file, suffix: suffix) }
        guard let input = try? await scan.value else { return nil }
        paddingInputs[file] = input
        return input
    }

    /// The range of the file at `position` without the padding at its joins. A neighbour that the host does not join
    /// takes no part, so the edge next to it stays. A file that cannot be read keeps every frame.
    private func paddingRange(_ original: Range<Int64>, url: URL, position: Int) async -> Range<Int64> {
        guard let hooks = paddingTrim, songs.indices.contains(position) else { return original }
        let current = songs[position]
        var previous = playedNeighbour(of: position)
        if position > 0, joinedSuccessor(of: position - 1) != nil, let file = hooks.files(songs[position - 1]) {
            guard let input = await inspect(file, songs[position - 1]) else { return original }
            previous = .known(input)
        }
        // Read once: the check after the scans compares the queue with the track that the cut was decided for.
        let successor = songs.indices.contains(position + 1) ? songs[position + 1] : nil
        var next = streamedNeighbour(joinedSuccessor(of: position))
        if let joined = joinedSuccessor(of: position), let file = hooks.files(joined) {
            guard let input = await inspect(file, joined) else { return original }
            next = .known(input)
        }
        // A file without a join to cut plays as with the trim off, so it is not read.
        if case .none = previous, case .none = next { return original }
        guard let own = await inspect(url, current), !Task.isCancelled else { return original }
        let cuts = PaddingTrim.cuts(own, after: previous, before: next)
        let lower = original.lowerBound + cuts.head
        let upper = original.upperBound - cuts.tail
        guard lower < upper else { return original }
        if cuts.tail > 0 {
            // A queue edit can replace the next track during the scans. The tail then needs a new decision.
            guard songs.indices.contains(position + 1), songs[position + 1].id == successor?.id else {
                return await paddingRange(original, url: url, position: position)
            }
            cutTail = position
        }
        edges[position] = own
        paddingCuts[position] = cuts
        return lower..<upper
    }

    /// Cuts the start of a stream that follows on a joined track. It returns the frames that it removed.
    private func trimHead(of held: inout HeldAudio, position: Int, format: AVAudioFormat) -> Int64 {
        let scan = PaddingDetector.scanHead(
            held.head(PaddingTrim.windowFrames(format.sampleRate)), sampleRate: format.sampleRate,
            settings: PaddingTrim.settings)
        let own = Self.edge(head: scan, frames: held.frames, format: format)
        let before = held.frames
        held.cutHead(Int(PaddingTrim.cuts(own, after: playedNeighbour(of: position), before: .none).head))
        let cut = Int64(before - held.frames)
        paddingCuts[position, default: .init()].head = cut
        return cut
    }

    /// Cuts the end of a stream, when all of it is decoded, and keeps the scan for the track after it.
    private func trimTail(of held: inout HeldAudio, position: Int, format: AVAudioFormat) {
        let scan = PaddingDetector.scanTail(
            held.tail(PaddingTrim.windowFrames(format.sampleRate)), sampleRate: format.sampleRate,
            settings: PaddingTrim.settings)
        let own = Self.edge(tail: scan, frames: held.frames, format: format)
        edges[position] = own
        let next = streamedNeighbour(joinedSuccessor(of: position))
        let cut = PaddingTrim.cuts(own, after: .none, before: next).tail
        held.cutTail(Int(cut))
        paddingCuts[position, default: .init()].tail = cut
        if cut > 0 { cutTail = position }
    }

    private static func edge(
        head: PaddingDetector.EdgeScan = .skipped, tail: PaddingDetector.EdgeScan = .skipped, frames: Int,
        format: AVAudioFormat
    ) -> PaddingTrim.Input {
        PaddingTrim.Input(
            gate: .workaround, range: 0..<Int64(frames), sampleRate: format.sampleRate,
            channels: Int(format.channelCount),
            scan: StoredScan(settings: PaddingTrim.settings, sampleRate: format.sampleRate, head: head, tail: tail))
    }

    private func scheduleFile(_ url: URL, position: Int, offset: Double, generation: Int) async throws -> Bool {
        let file = try AVAudioFile(forReading: url)
        if let info = M4AGaplessInfo.parse(fileAt: url), info.valid > file.length {
            let song = songs[position]
            let decoder = try await work { try Box(StreamDecoder(fileAt: url)) }.value
            try check(generation)
            stream = nil
            let original = decoder.playable ?? 0..<file.length
            let proposed = fileRange?(url, original) ?? original
            let playable =
                proposed.lowerBound >= original.lowerBound && proposed.upperBound <= original.upperBound
                    && !proposed.isEmpty
                ? proposed : original
            return try await scheduleDecoded(
                decoder, transfer: nil, song: song, position: position, offset: offset, generation: generation,
                range: playable)
        }
        switch try await connect(file.processingFormat, generation: generation) {
        case .gone: return false
        case .other:
            breakFormat(at: position)
            return false
        case .ready: break
        }
        guard let node else { return false }
        stream = nil
        let original = Self.playableRange(of: file)
        var proposed = fileRange?(url, original) ?? original
        if fileRange == nil, paddingTrim != nil {
            proposed = await paddingRange(original, url: url, position: position)
            try check(generation)
        }
        let playable =
            proposed.lowerBound >= 0 && proposed.upperBound <= file.length && !proposed.isEmpty
            ? proposed : original
        let range =
            offset > 0 ? Self.seekRange(playable, to: offset, sampleRate: file.processingFormat.sampleRate) : playable
        // The first track of a load waits on a node that does not play yet, so no render can overtake its read.
        if position != firstIndex, !leavesTimeToRead {
            let song = songs[position]
            let decoder = try await work { try Box(FilePCMDecoder(url, playable: playable)) }.value
            try check(generation)
            return try await scheduleDecoded(
                decoder, transfer: nil, song: song, position: position, offset: offset, generation: generation)
        }
        // A slow download leaves the player idle; the movement then starts at the current position.
        timeline.declare(position, frames: Int64(playable.count))
        let skipped = range.lowerBound - playable.lowerBound
        let rendered = playedSamples() ?? 0
        let placed = timeline.append(
            position, audio: skipped..<(skipped + Int64(range.count)), rendered: rendered)
        scheduledEnd = placed.upperBound
        let time = DispatchTime.now().uptimeNanoseconds
        node.scheduleSegment(
            file, startingFrame: range.lowerBound, frameCount: AVAudioFrameCount(range.count),
            at: AVAudioTime(sampleTime: placed.lowerBound, atRate: sampleRate),
            completionCallbackType: completionType, completionHandler: ended(position, generation: generation))
        probeEnqueue?(position, range, placed, rendered, time, DispatchTime.now().uptimeNanoseconds, nil)
        try sound()
        return true
    }

    /// Whether the node can read a segment before it has to play it. The node reads on its own thread, and a render
    /// before that read puts silence in place of the first frames. The free-running offline render has no clock, so
    /// no lead gives it time.
    private var leavesTimeToRead: Bool {
        guard !manualRendering || renderOnDemand else { return false }
        return Double(scheduledEnd - (playedSamples() ?? 0)) / sampleRate >= Self.fileReadSeconds
    }

    /// Decodes a track while it arrives, and keeps at most `aheadSeconds` of it on the node.
    private func scheduleStream(
        _ transfer: TrackTransfer, song: PlaybackTrack, position: Int, offset: Double, generation: Int
    ) async throws -> Bool {
        stream = (transfer, AudioBitrate.initial(song))
        consumed = 0
        heldFrames = 0
        let flag = cancelled
        let suffix = song.suffix ?? ""
        let trimsPadding = paddingTrim != nil
        let decoder: StreamDecoder
        do {
            decoder = try await work {
                try Box(StreamDecoder(transfer: transfer, suffix: suffix, cancelled: flag, paddingTrim: trimsPadding))
            }.value
        } catch {
            guard error is StreamDecoder.Failure || (error as? TrackTransfer.Failure) == .requiresCompleteFile else {
                throw error
            }
            // A decoder or metadata range that prevents early playback requires a complete file (ADR 0060).
            let url = try await transfer.finished()
            try check(generation)
            return try await scheduleFile(url, position: position, offset: offset, generation: generation)
        }
        try check(generation)
        return try await scheduleDecoded(
            decoder, transfer: transfer, song: song, position: position, offset: offset, generation: generation)
    }

    private func scheduleDecoded(
        _ decoder: any PCMSource, transfer: TrackTransfer?, song: PlaybackTrack, position: Int, offset: Double,
        generation: Int, range: Range<Int64>? = nil
    ) async throws -> Bool {
        switch try await connect(decoder.format, generation: generation) {
        case .gone: return false
        case .other:
            breakFormat(at: position)
            return false
        case .ready: break
        }
        let sourceRate = decoder.format.sampleRate
        let playable = range ?? decoder.playable ?? 0..<Int64(Double(song.duration ?? 0) * sourceRate)
        let selected = offset > 0 ? Self.seekRange(playable, to: offset, sampleRate: sourceRate) : playable
        let skipped = selected.lowerBound - playable.lowerBound
        if selected.lowerBound > (decoder.playable?.lowerBound ?? 0) {
            _ = try await work { try Box(decoder.seek(to: selected.lowerBound)) }
        }
        let rate = sampleRate
        let expected = (range ?? decoder.playable).map { _ in Int64(selected.count) }
        let reader = PCMReader(format: decoder.format, frames: expected) { try decoder.read(frames: $0) }
        var emitted = skipped
        let origin = emitted
        var fullLength = emitted + (expected ?? Int64(playable.count))
        timeline.declare(position, frames: fullLength)
        let ahead = Int64((Self.aheadSeconds - Self.chunkSeconds * 2) * rate)
        // A stream has no end to read in advance, so its last window waits off the node until the decoder ends.
        let trims = transfer != nil && paddingTrim != nil && decoder.gate == .workaround
        let window = trims ? PaddingTrim.windowFrames(sourceRate) : 0
        var headWaits = trims && position > firstIndex
        var held = HeldAudio(reserve: window)
        /// The frame of the track that the next buffer on the node starts with.
        var placed = emitted
        reading: while true {
            let arrived = transfer.map { arrivedFrames($0, rate: rate) } ?? fullLength
            openNext(after: position, decoded: emitted - origin + arrived, ahead: ahead)
            if scheduledEnd - (playedSamples() ?? 0) >= ahead {
                if let transfer {
                    try startIfReady(transfer, remaining: Double(fullLength - emitted) / rate)
                } else {
                    try sound()
                }
                try await Task.sleep(for: Self.watchInterval)
                try check(generation)
                continue
            }
            let decoded = try await work { try Decoded(decoder, reader: reader) }
            try check(generation)
            if let transfer { stream = (transfer, AudioBitrate.current(song, observed: decoded.bitrate)) }
            consumed = decoded.consumed
            switch decoded.output {
            case .audio(let buffer):
                held.append(buffer)
                emitted += Int64(buffer.frameLength)
                if headWaits {
                    // A short read can hold less than the window.
                    guard held.frames >= window else { continue reading }
                    headWaits = false
                    let cut = trimHead(of: &held, position: position, format: decoder.format)
                    emitted -= cut
                    fullLength -= cut
                    timeline.declare(position, frames: fullLength)
                }
                while let ready = held.release() {
                    enqueue(ready, position: position, audioStart: placed, last: false, generation: generation)
                    placed += Int64(ready.frameLength)
                }
                heldFrames = AVAudioFrameCount(held.frames)
                if let transfer {
                    try startIfReady(transfer, remaining: Double(fullLength - emitted) / rate)
                } else if placed > origin {
                    try sound()
                }
            case .end:
                guard !held.isEmpty else { throw StreamDecoder.Failure.status(kAudioFileEndOfFileError) }
                if headWaits { _ = trimHead(of: &held, position: position, format: decoder.format) }
                if trims { trimTail(of: &held, position: position, format: decoder.format) }
                let rest = held.drain()
                for (index, buffer) in rest.enumerated() {
                    enqueue(
                        buffer, position: position, audioStart: placed, last: index == rest.count - 1,
                        generation: generation)
                    placed += Int64(buffer.frameLength)
                }
                // The decoder knows the exact length now, also where the file declared none.
                timeline.declare(position, frames: placed)
                break reading
            }
        }
        heldFrames = 0
        try sound()
        return true
    }

    func enqueue(
        _ buffer: AVAudioPCMBuffer, position: Int, audioStart: Int64, last: Bool, generation: Int
    ) {
        guard let node else { return }
        let rendered = playedSamples() ?? 0
        let audio = audioStart..<(audioStart + Int64(buffer.frameLength))
        let placed = timeline.append(position, audio: audio, rendered: rendered)
        scheduledEnd = placed.upperBound
        let pcm: [Float]?
        if probeEnqueue != nil, let channel = buffer.floatChannelData?[0] {
            pcm = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        } else {
            pcm = nil
        }
        let time = DispatchTime.now().uptimeNanoseconds
        node.scheduleBuffer(
            buffer, at: AVAudioTime(sampleTime: placed.lowerBound, atRate: sampleRate), options: [],
            completionCallbackType: completionType,
            completionHandler: last ? ended(position, generation: generation) : nil)
        probeEnqueue?(position, audio, placed, rendered, time, DispatchTime.now().uptimeNanoseconds, pcm)
        if starved, playing, pausedAt == nil { endStall() }
    }

    /// Audio that arrives before the node paused ends the stall. A node that still plays sounds that audio at once,
    /// so the fade-out of the stall must not mute it, and the pause must not cut it. Without the start threshold, a
    /// stall that ends again fades out again.
    private func endStall() {
        starved = false
        halting?.cancel()
        halting = nil
        if silenced { rampUp(from: nil) }
        report()
    }

    private func ended(
        _ position: Int, generation: Int
    ) -> @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void {
        let deliverCompletion = deliverCompletion
        return { @Sendable [weak self] _ in
            // The engine calls this on its own thread.
            deliverCompletion { [weak self] in self?.finished(position, generation: generation) }
        }
    }

    /// Starts the first sound, or ends a refill, once the start threshold of ADR 0060 is met. Encoded bytes that
    /// arrived but wait undecoded count as buffered audio.
    private func startIfReady(_ transfer: TrackTransfer, remaining: Double) throws {
        guard !started || starved, let stream else { return }
        let decoded = Double(scheduledEnd - (playedSamples() ?? 0)) / sampleRate
        let encoded = Double(transfer.bufferedBytes(from: consumed)) * 8 / stream.bitrate
        // A complete file needs no network estimate.
        let throughput = transfer.snapshot.complete ? Double.infinity : transfer.throughput
        guard decoded >= StartThreshold.minimum || remaining <= 0 else { return report() }
        if let target = StartThreshold.seconds(bitrate: stream.bitrate, throughput: throughput, remaining: remaining),
            decoded + encoded + Double(heldFrames) / sampleRate >= target
        {
            try sound()
        } else {
            report()
        }
    }

    /// Lets the node sound. A paused session keeps it silent; `resume` starts it.
    private func sound() throws {
        started = true
        starved = false
        if playing, let node {
            if let wait = soundWait() {
                startLater(node, after: wait)
            } else {
                try start(node)
            }
        }
        report()
    }

    /// How long the first sound still waits for the fade-out and the gap. Nil when it may start now.
    private func soundWait() -> Duration? {
        guard let earliestSound else { return nil }
        let wait = earliestSound - .now
        if wait > .zero { return wait }
        self.earliestSound = nil
        return nil
    }

    private func startLater(_ node: AVAudioPlayerNode, after wait: Duration) {
        let generation = generation
        activation?.cancel()
        activation = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let self, generation == self.generation, !Task.isCancelled, self.playing else { return }
            do {
                try self.start(node)
                self.report()
            } catch {
                self.onEvent?(.failed(PlaybackFailure(error)))
            }
        }
    }

    private var outFrames: Int { Int((fadeOptions.outSeconds * sampleRate).rounded()) }
    private var inFrames: Int { Int((fadeOptions.inSeconds * sampleRate).rounded()) }

    /// True while the graph makes sound that a fade-out has to cover.
    /// A stall counts until its fade-out pauses the node, because the node still plays until then.
    var isSounding: Bool {
        guard let node else { return false }
        return started && node.isPlaying
    }

    /// Starts the node from silence, so a start inside a waveform (a seek, a resume) does not click.
    /// A node that still plays only ramps up again, when a fade-out silenced it: a second start would dip it.
    func start(_ node: AVAudioPlayerNode) throws {
        guard !node.isPlaying else {
            if silenced { rampUp(from: nil) }
            pausedAt = nil
            return
        }
        if outputPaused, let engine {
            // A start while the output queue still pauses this engine would race that pause.
            guard !output.isBusy else { return startAfterPause(node) }
            try engine.start()
            outputPaused = false
        }
        if let old = outgoing {
            crossfade(from: old)
        } else if let waiting = crossfadeTrigger, !waiting.isFired {
            // A second seek replaced the graph before it sounded: this graph releases the old one.
            silenced = false
            fade?.ramp(from: 0, to: 1, frames: inFrames, curve: fadeOptions.inCurve, onSignal: true, fires: waiting)
        } else {
            rampUp(from: 0)
        }
        try node.playAudio()
        pausedAt = nil
    }

    /// Starts the node once the output queue has paused its engine. A pause or a reset cancels the wait.
    private func startAfterPause(_ node: AVAudioPlayerNode) {
        let generation = generation
        outputStart?.cancel()
        outputStart = Task { [weak self, output] in
            await output.idle()
            guard let self, generation == self.generation, !Task.isCancelled else { return }
            outputStart = nil
            do {
                try start(node)
                report()
            } catch {
                onEvent?(.failed(PlaybackFailure(error)))
            }
        }
    }

    private func rampUp(from level: Float?) {
        halting?.cancel()
        halting = nil
        silenced = false
        // A start from silence waits for the first sound: the node can begin to play after the ramp was asked for.
        fade?.ramp(from: level, to: 1, frames: inFrames, curve: fadeOptions.inCurve, onSignal: level == 0)
    }

    /// The new graph sounds: it fades in with the fade-in curve and length while the old one fades out with the
    /// fade-out curve and length.
    private func crossfade(from old: Outgoing) {
        outgoing = nil
        halting?.cancel()
        halting = nil
        silenced = false
        // Both ramps start at the first sounding frame of the new position, so the mix never dips or doubles.
        let trigger = FadeTrigger()
        crossfadeTrigger = trigger
        fade?.ramp(from: 0, to: 1, frames: inFrames, curve: fadeOptions.inCurve, onSignal: true, fires: trigger)
        retire(old.engine, old.fade, sounding: true, rate: old.rate, curve: fadeOptions.outCurve, after: trigger)
    }

    /// Starts the fade-out of the old graph of a crossfade at once, with the fade-out curve and length. A no-op
    /// when the new sound already started it.
    private func releaseCrossfade() {
        crossfadeTrigger?.force()
        crossfadeTrigger = nil
    }

    /// Fades the parked graph out and stops it. A load that never gets ready must not leave it playing.
    private func retireOutgoing() {
        guard let old = outgoing else { return }
        outgoing = nil
        retire(old.engine, old.fade, sounding: true, rate: old.rate, curve: fadeOptions.outCurve)
    }

    /// Ramps the sound to silence over `frames`, then runs `body`. A start or a discard cancels the wait.
    /// `delay` holds the ramp back so that it ends with the scheduled audio, and `extra` keeps the node up after
    /// the ramp for the output latency of the device.
    private func halt(
        frames: Int, delay: Double = 0, extra: Double = 0.03, then body: @escaping @MainActor () -> Void
    ) {
        halting?.cancel()
        guard let fade else { return body() }
        silenced = true
        let wait = Double(frames) / sampleRate + extra
        if delay <= 0 { fade.ramp(to: 0, frames: frames, curve: fadeOptions.outCurve) }
        // The render thread runs the ramp, so the sleeps only place it in time.
        halting = Task {
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                fade.ramp(to: 0, frames: frames, curve: self.fadeOptions.outCurve)
            }
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            halting = nil
            body()
        }
    }

    /// Stops a replaced engine after its sound faded out, so a skip does not cut the wave. The replaced load is
    /// already invalid, so nothing of it reaches the session. A silent engine stops at once. Returns the seconds
    /// until the engine stops, or 0 when it stopped at once. A tap on the engine stays until the engine has made
    /// the last block of the fade, so that a capture hears the whole fade-out.
    @discardableResult
    private func retire(
        _ engine: AVAudioEngine?, _ fade: FadeControl?, sounding: Bool, rate: Double, curve: FadeCurve,
        after trigger: FadeTrigger? = nil
    ) -> Double {
        guard let engine else { return 0 }
        let tap = taps.first { $0.engine === engine }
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
    private func watch(_ generation: Int) {
        guard watchesStarvation else { return }
        watcher = Task { [weak self] in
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
            let lead = Int64(outFrames) + Int64(sampleRate * (Self.watchInterval / .seconds(1)))
            let remaining = scheduledEnd - played
            if playing, started, !starved, decoding, let node, node.isPlaying, remaining <= lead {
                // A pause keeps the next sample in place on the timeline until the refill is ready.
                starved = true
                let generation = generation
                // The ramp ends with the audio, and the node stops one watch tick after the audio, so the end of
                // the movement is reported before the stop.
                let frames = Int(min(Int64(outFrames), max(remaining, 0)))
                halt(
                    frames: frames, delay: Double(max(remaining, 0) - Int64(frames)) / sampleRate,
                    extra: Self.watchInterval / .seconds(1)
                ) { [weak self] in
                    guard let self, generation == self.generation, self.starved else { return }
                    self.pausedAt = self.playedSamples()
                    node.pause()
                }
            }
            timeline.prune(before: played)
        }
        report()
    }

    /// Tells the session whether the listener waits, and whether the connection is the reason.
    private func report() {
        var wait: PlaybackWait?
        if playing && (!started || starved) {
            let slow = stream.map { $0.transfer.isSlow(below: $0.bitrate) } ?? false
            wait = PlaybackWait(kind: started ? .resume : .start, slow: slow)
        }
        guard wait != reported else { return }
        reported = wait
        onEvent?(.waiting(wait))
    }

    private func finished(_ position: Int, generation: Int) {
        guard generation == self.generation, isRunning else { return }
        lastEnded = position
        onEvent?(.movementEnded(position))
        reportFormatBreak()
    }

    /// Runs decoder work on the worker queue, where its reads may wait for bytes.
    private func work<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        guard let worker else { throw CancellationError() }
        return try await withCheckedThrowingContinuation { continuation in
            worker.async { continuation.resume(with: Result { try body() }) }
        }
    }

    /// The decoder and its buffers cross to the main actor here. Only one queue uses each at a time.
    private struct Box<Value>: @unchecked Sendable {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    /// One decoder read: its output, and the decoder's bitrate and place in the file after it.
    private struct Decoded: @unchecked Sendable {
        var output: PCMReader.Output
        var bitrate: Double?
        var consumed: Int64

        init(_ decoder: any PCMSource, reader: PCMReader) throws {
            output = try reader.next(
                frames: AVAudioFrameCount(GaplessEngine.chunkSeconds * reader.format.sampleRate))
            bitrate = decoder.observedBitrate
            consumed = decoder.consumed
        }
    }

    /// The part of a movement that plays after a seek. It keeps at least one frame, so the movement still ends
    /// and the next one follows.
    nonisolated static func seekRange(_ range: Range<Int64>, to seconds: Double, sampleRate: Double) -> Range<Int64> {
        let frame = seconds.isFinite ? Int64((seconds * sampleRate).rounded()) : 0
        let skip = min(max(frame, 0), max(Int64(range.count) - 1, 0))
        return (range.lowerBound + skip)..<range.upperBound
    }

    /// The frames of a decoded file that belong to the recording: the gapless data of an MP3 or an M4A file, else
    /// every frame. The container tells an M4A file, because a stored track may carry no extension.
    nonisolated static func playableRange(of file: AVAudioFile) -> Range<Int64> {
        if file.url.pathExtension.lowercased() == "mp3",
            let data = try? Data(contentsOf: file.url, options: .mappedIfSafe),
            let header = MP3GaplessInfo.parse(data)
        {
            return header.playableRange(decodedLength: file.length)
        }
        if let info = M4AGaplessInfo.parse(fileAt: file.url) {
            return info.playableRange(decodedLength: file.length)
        }
        return 0..<file.length
    }
}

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

/// Pauses and stops engines in order on one queue. `AVAudioEngine.pause()` waits for a system audio thread at the
/// default QoS class, so a pause on the main actor is a priority inversion and a hang risk.
private final class OutputSwitch: Sendable {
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

    private struct Held: @unchecked Sendable {
        let engine: AVAudioEngine
        init(_ engine: AVAudioEngine) { self.engine = engine }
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
private final class GraphTap {
    let engine: AVAudioEngine
    private let sink: any OutputTapSink
    private let gate: TapGate
    private(set) var removed = false

    init(engine: AVAudioEngine, sink: any OutputTapSink, gate: TapGate) {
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
