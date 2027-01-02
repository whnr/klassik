import AVFoundation
import KlassikEngine
import MediaPlayer
import Observation
import SwiftUI
import os

/// Owns the server and the queue. A view says what to play and reads the state; it never passes a client
/// and never asks an engine for progress.
@MainActor @Observable
final class PlaybackSession {
    /// How far the current movement and the whole item have played.
    struct Progress {
        var movement: Int
        var elapsed: Double
        var duration: Double
        var workElapsed: Double
        var workDuration: Double
        /// The length of each track, for the gaps in the whole-work bar.
        var durations: [Double]
    }

    // Views read these one by one, so that the ticking position does not redraw a view that ignores it.
    private(set) var item: QueueItem? {
        didSet { lockScreen.hasNext = hasNext }
    }
    private(set) var upNext: [QueueItem] = [] {
        didSet { lockScreen.hasNext = hasNext }
    }
    private(set) var movement: Int? {
        didSet {
            applyGain()
            lockScreen.update()
            lockScreen.hasNext = hasNext
        }
    }

    /// Both playing cover slots follow the audible movement, including a start within a recording.
    var coverSong: Song? {
        guard let songs = item?.recording.songs else { return nil }
        guard let movement, songs.indices.contains(movement) else { return songs.first }
        return songs[movement]
    }
    private(set) var position = 0.0
    private(set) var segments: [Double] = []
    var isPaused: Bool { !playback.shouldPlay }
    /// The quiet line replaces the times during a slow connection or an offline stop.
    var slowLine: String? {
        if immediateOffline.isOffline, rejectedStart { return RowDimming.spoken }
        guard offlineStopped, let item, let movement else { return waitingLine }
        // A queue edit can put local music after the stop, and then the line is wrong.
        return nextLocal(in: [item] + upNext, from: movement) == nil ? immediateOffline.stopLine : waitingLine
    }
    private var rejectedStart = false
    private var waitingLine: String?
    private var offlineStopped = false
    /// The engine took the current track. Offline, that track plays on even when its recording is not whole.
    private var currentStarted = false
    /// The library and search read the same connection.
    let connection: ServerConnection
    private var immediateOffline: OfflineState { connection.immediateOffline }
    private(set) var queueEnded = false
    private(set) var error: String?
    /// AppModel gives it the covers of the songs.
    let lockScreen: LockScreen
    private let settings: PlaybackSettings
    var leveling: VolumeLeveling {
        get { settings.leveling }
        set {
            settings.leveling = newValue
            applyGain()
            syncGainStage()
        }
    }

    /// Shows the quality line under the playback bar.
    var showsAudioQuality: Bool {
        get { settings.showsAudioQuality }
        set {
            settings.showsAudioQuality = newValue
            refreshQuality()
        }
    }

    /// How the pages, the timeline and the lock screen write movement numbers.
    var movementNumbering: MovementNumbering {
        get { settings.movementNumbering }
        set {
            settings.movementNumbering = newValue
            lockScreen.update()
        }
    }

    /// The quality line of the playing movement, or nil when the setting is off or nothing plays.
    private(set) var qualityLine: String?

    /// Cuts the silence at joins of MP3 files without gapless data. Off by default: off plays every frame.
    var closesMP3Gaps: Bool {
        get { settings.closesMP3Gaps }
        set {
            settings.closesMP3Gaps = newValue
            applyPaddingTrim()
        }
    }

    /// The choice counts from the current position on, so the time before it is saved first.
    var scrobblesEnabled: Bool {
        get { settings.scrobblesEnabled }
        set {
            savePosition()
            settings.scrobblesEnabled = newValue
        }
    }
    /// Why listening data waits on the device. The Library shows it in the one server status.
    private(set) var listeningTrouble: ServerTrouble?

    /// A different login must never receive the queue of this login.
    @ObservationIgnored var server: (any ServerPort)? {
        didSet {
            savePosition()
            if item != nil { persistQueue() }
            reset()
            upNext = []
            readAhead.update()
            canSaveQueue = false
            queueRevision += 1
            restored = false
            history?.endListening()
            history = server.map { server in
                let key = server.listeningDataKey
                if let existing = histories[key] {
                    existing.server = server
                    return existing
                }
                let created = PlaybackHistory(server: server, defaults: defaults)
                histories[key] = created
                return created
            }
            listeningTrouble = nil
            connection.reportPlayback(nil)
            let currentHistory = history
            history?.onTrouble = { [weak self, weak currentHistory] trouble in
                guard let self, self.history === currentHistory else { return }
                self.listeningTrouble = trouble
            }
            history?.onPlay = { [weak self, weak currentHistory] id in
                guard let self, self.history === currentHistory else { return }
                self.onPlay?(id)
            }
            history?.playContext = { [weak self, weak currentHistory] id in
                guard let self, self.history === currentHistory else { return (nil, nil) }
                return self.playContext?(id) ?? (nil, nil)
            }
            history?.retryScrobbles()
            lockScreen.clear()
        }
    }

    /// False on the last movement of the last item, where Next has nowhere to go.
    var hasNext: Bool {
        guard let item, let movement else { return false }
        return movement + 1 < item.recording.songs.count || !upNext.isEmpty
    }

    var work: WorkIndex.Work? { item?.work }
    var recording: WorkIndex.Recording? { item?.recording }

    var progress: Progress? {
        guard recording != nil, let movement, segments.indices.contains(movement) else { return nil }
        return Progress(
            movement: movement, elapsed: position, duration: segments[movement],
            workElapsed: segments[..<movement].reduce(0, +) + position, workDuration: segments.reduce(0, +),
            durations: segments)
    }

    /// Login changes must share pending events and in-flight writes for each account.
    private var histories: [String: PlaybackHistory] = [:]
    private var history: PlaybackHistory?
    private var queueRevision = 0
    private var restored = false
    private var canSaveQueue = false
    private var lastQueueSave = ContinuousClock.now
    private var playback = PlaybackState()
    private var waiting = SlowConnectionLine()
    private var lineTask: Task<Void, Never>?
    private let readAhead: ReadAhead
    private let notifications = PlaybackNotifications()
    private var positionTask: Task<Void, Never>?
    /// Engine reconfiguration can erase its timeline before the notification reaches the main actor.
    private var checkpoint: (movement: Int, elapsed: Double)?
    /// Pause can reach the main actor before the final completion does.
    private var recordingCompleted = false
    /// The current recording starts here in the engine's queue-wide track indices.
    private var engineBase = 0
    /// The tracks that the engine plays, from the first one of its load.
    private var engineSongs: [Song] = []
    /// Internal so that the tests can check the engine that the app builds.
    let engine: any PlaybackEngine
    private let store: TrackStore
    private let defaults: UserDefaults
    /// Replaces the leveling setting as the source of the volume change. Nil keeps the setting.
    private let gainStage: (any GainStage)?
    private static let log = Logger(subsystem: "de.whnr.klassik", category: "playback")

    init(
        engine: any PlaybackEngine, store: TrackStore, defaults: UserDefaults = .standard,
        connection: ServerConnection? = nil, gainStage: (any GainStage)? = nil,
        nowPlaying: any NowPlayingCenter = MPNowPlayingInfoCenter.default(),
        remoteCommands: MPRemoteCommandCenter? = .shared()
    ) {
        self.engine = engine
        self.connection = connection ?? ServerConnection(defaults: defaults)
        self.store = store
        self.defaults = defaults
        self.gainStage = gainStage
        settings = PlaybackSettings(defaults)
        lockScreen = LockScreen(center: nowPlaying, remoteCommands: remoteCommands)
        readAhead = ReadAhead(engine: engine, store: store)
        engine.useGainStage(wantsGainStage)
        engine.onEvent = { [weak self] event in self?.engineEvent(event) }
        store.networkAllowed = self.connection.dataMode != .offline
        self.connection.onDataMode = { [weak self] old in self?.dataModeChanged(from: old) }
        store.willClearMusic = { [weak self] in self?.musicCleared() }
        applyPaddingTrim()
        observeAudioSession()
        readAhead.place = { [weak self] in self?.readAheadPlace }
        lockScreen.connect(
            track: { [weak self] in self?.lockScreenTrack }, perform: { [weak self] in self?.perform($0) })
        lockScreen.hasNext = hasNext
    }

    private func dataModeChanged(from old: DataMode) {
        let mode = connection.dataMode
        store.networkAllowed = mode != .offline
        if mode != .offline { rejectedStart = false }
        guard mode != old else { return }
        if mode == .offline || old == .offline { queueChanged() }
        readAhead.update()
    }

    /// Reads the playback settings again after a restore wrote them. A setting that stays the same keeps its state.
    func reloadSettings() {
        let stored = PlaybackSettings(defaults)
        if stored.scrobblesEnabled != scrobblesEnabled { scrobblesEnabled = stored.scrobblesEnabled }
        if stored.leveling != leveling { leveling = stored.leveling }
        if stored.showsAudioQuality != showsAudioQuality { showsAudioQuality = stored.showsAudioQuality }
        if stored.closesMP3Gaps != closesMP3Gaps { closesMP3Gaps = stored.closesMP3Gaps }
        if stored.movementNumbering != movementNumbering { movementNumbering = stored.movementNumbering }
    }

    // MARK: Server history

    @ObservationIgnored var onPlay: ((String) -> Void)?
    @ObservationIgnored var playContext: ((String) -> (song: Song?, latest: Date?))?

    func projectedPlays(over songs: [Song]) -> [Song] {
        history?.projectedPlays(over: songs) ?? []
    }

    func confirmPlays(in songs: [Song]) {
        history?.confirmPlays(in: songs)
    }

    var hasPendingQueue: Bool { history?.hasPendingQueue == true }

    /// Stop without publishing an empty queue or a final play.
    func retire() {
        for history in histories.values { history.retire() }
        server = nil
        engine.onEvent = nil
        lockScreen.retire()
    }

    func finishRetirement() async {
        for history in histories.values { await history.flush() }
    }

    /// A slow launch response must not replace a queue that the listener has already started.
    func restoreQueue(album: @MainActor (String) -> WorkIndex.Album? = { _ in nil }) async {
        guard !restored, item == nil, let history else { return }
        let revision = queueRevision
        do {
            let saved = try await history.restore(album: album)
            guard self.history === history, queueRevision == revision, !restored, item == nil else { return }
            restored = true
            listeningTrouble = history.trouble
            guard let saved, let first = saved.items.first else { return }
            upNext = Array(saved.items.dropFirst())
            start(first, from: saved.movement, offset: saved.position, paused: true, save: false)
        } catch {
            if self.history === history, queueRevision == revision, !restored {
                listeningTrouble = ServerTrouble(error) ?? listeningTrouble
            }
        }
    }

    func synchronizeListeningData() async {
        history?.retryScrobbles()
        if canSaveQueue || restored { await history?.retryQueue() }
        await history?.flush()
    }

    /// Saves before the app enters the background, where iOS can suspend a paused session.
    func saveQueue() async {
        savePosition()
        persistQueue()
        await history?.flush()
    }

    private func persistQueue() {
        guard canSaveQueue, let history else { return }
        history.save(items: item.map { [$0] + upNext } ?? [], movement: movement ?? 0, position: position)
        lastQueueSave = .now
    }

    private func hear(through found: (movement: Int, elapsed: Double)) {
        guard let item, let movement, found.movement >= movement else { return }
        for index in movement...found.movement where segments.indices.contains(index) {
            history?.hear(
                item: item, movement: index, position: index == found.movement ? found.elapsed : segments[index],
                duration: segments[index], enabled: scrobblesEnabled)
        }
    }

    // MARK: Queue

    /// Plays one item. On the item that already plays, it pauses or resumes, as a tap on its tinted row does.
    /// Any other item replaces the queue.
    func play(_ item: QueueItem) {
        if let playing = self.item, playing.recording.id == item.recording.id {
            togglePause()
        } else {
            play(queue: [item])
        }
    }

    /// Plays one item from a movement. A movement of the playing item only moves the position and keeps the
    /// queue. Any other item replaces the queue.
    func play(_ item: QueueItem, from movement: Int, at position: Double = 0) {
        if let playing = self.item, playing.recording.id == item.recording.id {
            guard permitsStart([playing], from: movement) else { return }
            start(playing, from: movement, offset: position, preserveListen: true)
        } else {
            play(queue: [item], from: movement, at: position)
        }
    }

    /// Replaces the queue. The first item plays, the others wait.
    func play(queue items: [QueueItem], from movement: Int = 0, at position: Double = 0) {
        guard let first = items.first, server != nil, permitsStart(items, from: movement) else { return }
        upNext = Array(items.dropFirst())
        start(first, from: movement, offset: position)
    }

    /// Puts an item at the top of the queue. With nothing playing, it plays at once.
    func playNext(_ item: QueueItem) {
        guard self.item != nil else { return play(queue: [item]) }
        upNext.insert(item, at: 0)
        queueChanged()
    }

    /// Puts an item at the end of the queue. With nothing playing, it plays at once.
    func addToQueue(_ item: QueueItem) {
        guard self.item != nil else { return play(queue: [item]) }
        upNext.append(item)
        queueChanged()
    }

    /// Skips to the next item in the queue.
    func nextItem() {
        guard !upNext.isEmpty, server != nil else { return }
        start(upNext.removeFirst(), from: 0)
    }

    /// Plays a queued item and drops the items before it.
    func playQueued(_ id: QueueItem.ID) {
        guard server != nil, let index = upNext.firstIndex(where: { $0.id == id }) else { return }
        let item = upNext[index]
        guard permitsStart(Array(upNext.dropFirst(index)), from: 0) else { return }
        upNext.removeFirst(index + 1)
        start(item, from: 0)
    }

    func removeFromQueue(at offsets: IndexSet) {
        upNext.remove(atOffsets: offsets)
        queueChanged()
    }

    func moveInQueue(from source: IndexSet, to destination: Int) {
        upNext.move(fromOffsets: source, toOffset: destination)
        queueChanged()
    }

    /// A queue edit changes the tracks that the engine has not asked for yet, so the sound goes on. Only an edit of
    /// a track that the engine already scheduled loads again from the audible place.
    private func queueChanged() {
        savePosition()
        if let item {
            let current = movement ?? 0
            let songs = Array(engineSongs.prefix(engineBase)) + playableRun([item] + upNext, from: current)
            if engine.replace(songs.map(\.playbackTrack)) {
                engineSongs = songs
            } else if immediateOffline.isOffline, engine.isRunning, !store.isOffline(item.recording.songs[current]) {
                // The server cannot send this track again, so its arrived audio plays on. The shorter list makes its
                // end load the next music.
                engineSongs = Array(songs.prefix(engineBase + current + 1))
            } else if playback.shouldPlay {
                rebuild()
            } else {
                discardEngine()
            }
        }
        persistQueue()
        readAhead.update()
    }

    // MARK: Transport

    /// Goes to the next movement, or to the next item after the last movement. On the last movement of the last
    /// item it does nothing.
    func next() {
        guard let item, let movement else { return }
        if movement + 1 < item.recording.songs.count {
            start(item, from: movement + 1)
        } else {
            nextItem()
        }
    }

    /// Goes back to the start of the movement, or to the movement before if it has only just begun.
    func previous() {
        guard let item, let movement else { return }
        let restart = (located()?.elapsed ?? position) > 3 || movement == 0
        start(item, from: restart ? movement : movement - 1)
    }

    /// Moves to a position in the current movement. The movements after it schedule again, as after a skip,
    /// so they still join without a gap. A paused player stays paused.
    func seek(to seconds: Double) {
        guard let movement else { return }
        seek(movement: movement, to: seconds)
    }

    /// Moves to a position in any movement of the item that plays, as a scrub on the timeline does. A paused
    /// player stays paused.
    func seek(movement index: Int, to seconds: Double) {
        guard let item, item.recording.songs.indices.contains(index) else { return }
        if index != movement, !permitsStart([item], from: index) { return }
        start(item, from: index, offset: seconds, paused: !playback.wantsPlayback, preserveListen: true)
    }

    func togglePause() {
        if isPaused { resume() } else { pause() }
    }

    func pause() {
        rejectedStart = false
        handle(.pause)
    }

    func resume() {
        guard item != nil else { return }
        rejectedStart = false
        handle(.resume)
    }

    /// Stops playback and empties the queue.
    func stop() {
        canSaveQueue = true
        savePosition()
        history?.endListening()
        queueRevision += 1
        reset()
        upNext = []
        persistQueue()
        // Stop cancels all automatic preparation (ADR 0060).
        readAhead.update()
        lockScreen.clear()
    }

    // MARK: Events

    /// Applies what the audio session reported. Tests call it with the events that the notifications map to.
    func handle(_ event: PlaybackState.Event) {
        savePosition()
        let action = playback.handle(event)
        // A pause that no listener asked for names its cause in the device log.
        switch event {
        case .play, .resume, .pause, .stop: break
        default:
            Self.log.notice(
                "\(String(describing: event), privacy: .public): \(String(describing: action), privacy: .public)")
        }
        guard item != nil else { return }
        if recordingCompleted && playback.shouldPlay {
            completeRecording(resuming: true)
            return
        }
        switch action {
        case .none: break
        case .pause:
            savePosition()
            engine.pause()
            // Pause cancels the transfer of the next track, unless a download owns it. The engine can already
            // decode that transfer, so Resume then rebuilds from the audible checkpoint.
            if let next = readAheadPlace?.next, store.transfers[next.id] != nil, !store.isDownloading(next.id) {
                discardEngine()
            }
            clearWait()
        case .suspend:
            savePosition()
            discardEngine()
        case .rebuild:
            savePosition()
            rebuild()
        case .resume:
            if engine.isRunning {
                do { try engine.resume() } catch { playbackFailed(PlaybackFailure(error)) }
            } else {
                rebuild()
            }
        }
        lockScreen.update()
        persistQueue()
        readAhead.update()
    }

    /// Does what the lock screen, Control Center or the headphone buttons ask for.
    func perform(_ command: LockScreen.Command) {
        switch command {
        case .play: resume()
        case .pause: pause()
        case .toggle: togglePause()
        case .next: next()
        case .previous: previous()
        case .seek(let seconds): seek(to: seconds)
        }
    }

    private func engineEvent(_ event: PlaybackEngineEvent) {
        switch event {
        case .movementEnded(let ended): finished(ended)
        case .loading: break
        case .waiting(let wait): waited(wait)
        case .scheduled(let scheduled):
            refreshSegments()
            if scheduled == movement.map({ $0 + engineBase }) { lockScreen.update() }
        case .formatChanged:
            // `finished` already moved the checkpoint to the movement that needs the new format. A paused session
            // drops the engine, so that Resume builds the graph for that movement.
            if playback.shouldPlay { rebuild() } else { discardEngine() }
        case .configurationChanged: handle(.configurationChanged)
        case .problem(let failure): error = failure.text
        case .failed(let failure): playbackFailed(failure)
        case .serverFailed(let failure): playbackFailed(nil, trouble: ServerTrouble(engine: failure))
        }
    }

    private func finished(_ absolute: Int) {
        let ended = absolute - engineBase
        guard let item, let movement, ended >= movement, segments.indices.contains(ended) else { return }
        hear(through: (ended, segments[ended]))
        if ended + 1 < item.recording.songs.count {
            if absolute + 1 >= engineSongs.count
                || missing(item).contains(item.recording.songs[ended + 1].id)
            {
                discardEngine()
                start(item, from: ended + 1, paused: !playback.shouldPlay)
                return
            }
            checkpoint = (ended + 1, 0)
            position = 0
            self.movement = ended + 1
            history?.begin(item: item, movement: ended + 1, position: 0)
            persistQueue()
            readAhead.update()
        } else {
            recordingCompleted = true
            if playback.shouldPlay { completeRecording() }
        }
    }

    private func completeRecording(resuming: Bool = false) {
        if upNext.isEmpty {
            stop()
            queueEnded = true
        } else if let previous = item, let next = upNext.first {
            if engineBase + previous.recording.songs.count >= engineSongs.count
                || next.recording.songs.first.map({ missing(next).contains($0.id) }) == true
            {
                // The old graph can already sound in the missing item. Its position must not complete another item.
                discardEngine()
                start(upNext.removeFirst(), from: 0)
                return
            }
            history?.endListening()
            engineBase += previous.recording.songs.count
            item = upNext.removeFirst()
            recordingCompleted = false
            checkpoint = (0, 0)
            position = 0
            refreshSegments()
            movement = 0
            if let item { history?.begin(item: item, movement: 0, position: 0) }
            // A final completion can arrive after Pause. Keep the same node and its scheduled successor.
            if resuming {
                do { try engine.resume() } catch { playbackFailed(PlaybackFailure(error)) }
            }
            lockScreen.update()
            persistQueue()
            readAhead.update()
        }
    }

    // MARK: Engine

    private func start(
        _ item: QueueItem, from index: Int, offset: Double = 0, paused: Bool = false, save: Bool = true,
        preserveListen: Bool = false
    ) {
        guard server != nil, item.recording.songs.indices.contains(index) else { return }
        savePosition()
        var selected = item
        var movement = index
        var position = offset
        var unavailable = false
        let started = currentStarted && item.id == self.item?.id && index == self.movement
        if !paused, !canPlay(item, index, started: started) {
            let candidates = [item] + upNext
            if let (itemIndex, local) = nextLocal(in: candidates, from: index) {
                selected = candidates[itemIndex]
                movement = local
                position = 0
                upNext = Array(candidates.dropFirst(itemIndex + 1))
            } else {
                unavailable = true
            }
        }
        canSaveQueue = true
        queueRevision += 1
        reset()
        offlineStopped = unavailable
        currentStarted = started && !unavailable
        _ = playback.handle(paused || unavailable ? .pause : .play)
        self.item = selected
        checkpoint = (movement, position)
        self.position = position
        refreshSegments()
        self.movement = movement
        // No load follows an offline stop, so nothing else takes the output of the last track from the line.
        if unavailable { refreshQuality() }
        if !preserveListen { history?.endListening() }
        history?.begin(item: selected, movement: movement, position: position)
        if playback.shouldPlay { rebuild() }
        lockScreen.update()
        if save { persistQueue() }
        readAhead.update()
    }

    private func rebuild() {
        guard playback.shouldPlay, let item, let server, let checkpoint else { return }
        if !canPlay(item, checkpoint.movement, started: currentStarted) {
            start(item, from: checkpoint.movement, offset: checkpoint.elapsed, preserveListen: true)
            return
        }
        offlineStopped = false
        currentStarted = true
        discardEngine()
        position = checkpoint.elapsed
        movement = checkpoint.movement
        error = nil
        let store = store
        engineBase = 0
        let songs = playableRun([item] + upNext, from: checkpoint.movement)
        engineSongs = songs
        readAhead.soundRequested()
        engine.load(songs.map(\.playbackTrack), from: checkpoint.movement, offset: checkpoint.elapsed) {
            [weak self] track in
            // A queue edit changes the songs after the load, so the song comes from the current list.
            guard let song = self?.engineSongs.first(where: { $0.id == track.id }) else { throw CancellationError() }
            return try await store.source(for: song, client: server)
        }
        positionTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self else { return }
                self.savePosition()
                if self.playback.shouldPlay, self.lastQueueSave.duration(to: .now) >= .seconds(5) {
                    self.persistQueue()
                }
            }
        }
    }

    /// Offline, the tracks that do not play, because their recording is not whole on this iPhone (ADR 0061).
    private func missing(_ item: QueueItem) -> Set<String> {
        immediateOffline.isOffline ? OnThisIPhone.missingTracks(of: item.recording, in: store.offline) : []
    }

    /// A track that already started can load again from its complete file, for example after a seek.
    private func canPlay(_ item: QueueItem, _ movement: Int, started: Bool) -> Bool {
        let song = item.recording.songs[movement]
        return !missing(item).contains(song.id) || (started && store.isOffline(song))
    }

    /// A rejected explicit start must leave the audible queue intact.
    private func permitsStart(_ items: [QueueItem], from movement: Int) -> Bool {
        guard immediateOffline.isOffline, item != nil, nextLocal(in: items, from: movement) == nil else { return true }
        if let first = items.first, first.id == item?.id, movement == self.movement,
            currentStarted, first.recording.songs.indices.contains(movement),
            store.isOffline(first.recording.songs[movement])
        {
            return true
        }
        rejectedStart = true
        AccessibilityNotification.Announcement(RowDimming.spoken).post()
        return false
    }

    /// The first movement that plays, from a movement of the first item on.
    private func nextLocal(in items: [QueueItem], from movement: Int) -> (item: Int, movement: Int)? {
        for (index, item) in items.enumerated() {
            let songs = item.recording.songs
            let missing = self.missing(item)
            let first = index == 0 ? movement : 0
            if let local = songs.indices.dropFirst(first).first(where: { !missing.contains(songs[$0].id) }) {
                return (index, local)
            }
        }
        return nil
    }

    /// Keep the original indices through each local run. A completion skips the gap before the next load.
    /// The run always holds the current movement: a streamed track plays on when the network drops.
    private func playableRun(_ items: [QueueItem], from movement: Int) -> [Song] {
        var run: [Song] = []
        for (index, item) in items.enumerated() {
            let missing = self.missing(item)
            for (position, song) in item.recording.songs.enumerated() {
                if index > 0 || position > movement, missing.contains(song.id) { return run }
                run.append(song)
            }
        }
        return run
    }

    /// The engine applies the change at the next track that it schedules. A track that plays keeps its frames.
    private func applyPaddingTrim() {
        guard closesMP3Gaps else { return engine.usePaddingTrim(nil) }
        engine.usePaddingTrim(
            PaddingTrimHooks(
                files: { [weak store] track in store?.completeFile(track) },
                joins: { [weak self] tail, head in self?.trimJoins(tail, head) ?? false }))
    }

    /// Album order joins tracks across queue items. A shared work joins only inside one queued recording, so two
    /// performances of one work never join. The engine's list still holds the track of an item that just ended.
    private func trimJoins(_ tail: PlaybackTrack, _ head: PlaybackTrack) -> Bool {
        if let first = engineSongs.first(where: { $0.id == tail.id }),
            let second = engineSongs.first(where: { $0.id == head.id }), first.precedesOnAlbum(second)
        {
            return true
        }
        guard let item else { return false }
        return ([item] + upNext).contains { $0.recording.joins(tail.id, head.id) }
    }

    /// The kind and reason of a failure pause. A pause that no listener asked for names its cause in any log, so
    /// this text is public. It holds no path, title or other user data.
    static func failureCause(_ trouble: ServerTrouble?) -> String {
        switch trouble {
        case .unreachable: "server unreachable"
        case .refused: "server refused"
        case nil: "engine"
        }
    }

    /// A server failure pauses quietly: the Library shows its cause in the one server status (ADR 0060).
    private func playbackFailed(_ failure: PlaybackFailure?, trouble: ServerTrouble? = nil) {
        if let trouble { connection.reportPlayback(trouble) }
        savePosition()
        if immediateOffline.isOffline, let item, let checkpoint,
            !store.isOffline(item.recording.songs[checkpoint.movement])
        {
            start(item, from: checkpoint.movement, offset: checkpoint.elapsed, preserveListen: true)
            return
        }
        let text = failure?.text
        // An error text can carry a server URL or a file path, so it stays private.
        Self.log.error(
            "Paused by a failure: \(Self.failureCause(trouble), privacy: .public) \(text ?? "", privacy: .private)")
        _ = playback.handle(.pause)
        discardEngine()
        error = text
        lockScreen.update()
        persistQueue()
    }

    private func reset() {
        _ = playback.handle(.stop)
        discardEngine()
        item = nil
        movement = nil
        checkpoint = nil
        recordingCompleted = false
        error = nil
        offlineStopped = false
        rejectedStart = false
        currentStarted = false
        queueEnded = false
        position = 0
        segments = []
        engineBase = 0
    }

    private func discardEngine() {
        positionTask?.cancel()
        positionTask = nil
        engine.discard()
        clearWait()
    }

    /// Where playback is: the engine's answer, else the last saved place.
    private func located() -> (movement: Int, elapsed: Double)? {
        guard let movement, let checkpoint else { return nil }
        guard let found = engine.position(from: movement + engineBase) else { return checkpoint }
        // Render position can cross several boundaries before the audio-thread completions reach this actor.
        while let item, found.movement >= engineBase + item.recording.songs.count, !upNext.isEmpty,
            playback.shouldPlay
        {
            let last = item.recording.songs.count - 1
            hear(through: (last, segments[last]))
            let revision = queueRevision
            completeRecording()
            // A skip loads again, so the found position belongs to a graph that is gone.
            if queueRevision != revision { return self.checkpoint }
        }
        let local = found.movement - engineBase
        guard let item, item.recording.songs.indices.contains(local) else { return checkpoint }
        return (local, found.elapsed)
    }

    private func savePosition() {
        refreshQuality()
        guard let found = located(), let movement, found.movement >= movement else { return }
        refreshSegments()
        if playback.shouldPlay { hear(through: found) }
        checkpoint = (found.movement, found.elapsed)
        if position != found.elapsed { position = found.elapsed }
        refreshSegments()
        if movement != found.movement {
            self.movement = found.movement
            readAhead.update()
        }
    }

    private func refreshSegments() {
        guard let songs = item?.recording.songs else { return }
        let lengths = songs.indices.map { engine.duration(of: $0 + engineBase) ?? Double(songs[$0].duration ?? 0) }
        if lengths != segments { segments = lengths }
    }

    /// ReplayGain off leaves the gain stage out of the graph, so no stage scales the samples.
    private var wantsGainStage: Bool {
        if let gainStage { return !(gainStage is NoGainStage) }
        return leveling != .off
    }

    /// A graph that is already built keeps its stage. A change of the setting reloads it at the checkpoint.
    private func syncGainStage() {
        let wanted = wantsGainStage
        engine.useGainStage(wanted)
        guard let path = engine.signalPath, path.gainStage != wanted else { return }
        savePosition()
        if playback.shouldPlay { rebuild() } else { discardEngine() }
        // A discarded graph has no path, so the old reason must leave the line now, not at the next play.
        refreshQuality()
    }

    private func refreshQuality() {
        var line: String?
        if showsAudioQuality, let songs = item?.recording.songs, let movement, songs.indices.contains(movement) {
            line = AudioQuality.line(track: songs[movement].playbackTrack, path: engine.signalPath)
        }
        if line != qualityLine { qualityLine = line }
    }

    /// Album and recording gains are the same for each movement, so a change at the movement boundary is not
    /// audible.
    private func applyGain() {
        guard let recording, let movement, recording.songs.indices.contains(movement) else { return engine.setGain(0) }
        let track = recording.songs[movement].playbackTrack
        if let gainStage { return engine.setGain(gainStage.gain(for: track)) }
        // Only the work setting reads the other tracks, so the other settings skip the mapping.
        let group = leveling == .work ? recording.levelGroup(of: movement) : []
        engine.setGain(leveling.gain(for: track, in: group))
    }

    // MARK: Waiting and read-ahead

    /// The engine waits for bytes, or sound started. The line follows after one second (ADR 0060).
    private func waited(_ wait: PlaybackWait?) {
        if wait == nil {
            connection.reportPlayback(nil)
            readAhead.soundStarted()
        }
        waiting.update(wait, at: .now)
        refreshLine()
    }

    private func clearWait() {
        waiting.clear()
        refreshLine()
    }

    private func refreshLine() {
        lineTask?.cancel()
        lineTask = nil
        let now = ContinuousClock.now
        let text = waiting.text(at: now)
        if waitingLine != text { waitingLine = text }
        guard text == nil, let due = waiting.due, due > now else { return }
        lineTask = Task { [weak self] in
            try? await Task.sleep(until: due, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.refreshLine()
        }
    }

    /// Clear Music removes the files that playback reads. Playback pauses at its place, releases its decoders,
    /// and loads music again only on Play or Resume (ADR 0060).
    private func musicCleared() {
        guard item != nil else { return }
        if playback.wantsPlayback { handle(.pause) }
        savePosition()
        discardEngine()
        readAhead.update()
    }

    private var readAheadPlace: ReadAhead.Place? {
        guard let item, let movement, let server, let progress else { return nil }
        let requestedSongID: String? = engine.requestedMovement.flatMap { index in
            engineSongs.indices.contains(index) ? engineSongs[index].id : nil
        }
        return ReadAhead.Place(
            item: item, movement: movement, requestedSongID: requestedSongID,
            upNext: upNext, remaining: progress.duration - progress.elapsed,
            wantsPlayback: playback.wantsPlayback, mode: connection.readAheadMode, server: server)
    }

    // MARK: System

    /// The texts of one track of the playing item. The lock screen and the timeline read the same line here.
    func nowPlayingText(of movement: Int) -> NowPlayingText? {
        guard let work, let recording, recording.songs.indices.contains(movement) else { return nil }
        let labels = MovementNumbers.labels(of: recording.songs, numbering: movementNumbering)
        return NowPlayingText(song: recording.songs[movement], label: labels[movement], work: work)
    }

    private var lockScreenTrack: LockScreen.Track? {
        guard let recording, let movement, segments.indices.contains(movement),
            let text = nowPlayingText(of: movement)
        else { return nil }
        return LockScreen.Track(
            song: recording.songs[movement], text: text, duration: segments[movement], elapsed: position,
            isPaused: isPaused)
    }

    private func observeAudioSession() {
        notifications.observe(AVAudioSession.didBecomeInactiveNotification) { [weak self] notification in
            guard
                let context = notification.userInfo?[AVAudioSession.deactivationContextKey]
                    as? AVAudioSession.DeactivationContext,
                context.source == .system
            else { return }
            Task { @MainActor in self?.handle(.interruptionBegan) }
        }
        notifications.observe(AVAudioSession.resumptionRecommendationNotification) { [weak self] notification in
            guard
                let context = notification.userInfo?[AVAudioSession.resumptionContextKey]
                    as? AVAudioSession.ResumptionContext
            else { return }
            let shouldResume = context.recommendation == .shouldResume
            Task { @MainActor in self?.handle(.interruptionEnded(shouldResume: shouldResume)) }
        }
        notifications.observe(AVAudioSession.routeChangeNotification) { [weak self] notification in
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let previous =
                notification.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            let headphonesRemoved =
                previous?.outputs.contains {
                    [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP].contains($0.portType)
                } ?? false
            let event = PlaybackState.Event.routeChanged(
                oldDeviceUnavailable: reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
                headphonesRemoved: headphonesRemoved)
            Task { @MainActor in self?.handle(event) }
        }
        notifications.observe(AVAudioSession.mediaServicesWereLostNotification) { [weak self] _ in
            Task { @MainActor in self?.handle(.mediaServicesLost) }
        }
        notifications.observe(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in
            Task { @MainActor in self?.handle(.mediaServicesReset) }
        }
        // Secondary-audio hints concern soundtracks, not this app's primary music.
    }
}
