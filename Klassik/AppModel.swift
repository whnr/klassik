import Foundation
import KlassikEngine
import MediaPlayer
import Observation

@MainActor @Observable
final class AppModel {
    private(set) var credentials: ServerCredentials? {
        didSet { updateServer() }
    }
    /// The last answer of the server, kept on the device so the Server Connection page shows it at launch.
    private(set) var serverInfo: ServerInfo? {
        didSet { saveServerInfo() }
    }
    /// Whether the last check reached the server. Nil until the first check ends.
    private(set) var serverReached: Bool?
    private(set) var lastCheck: Date?
    private(set) var lastError: String?
    private(set) var lastErrorDate: Date?
    private(set) var isChecking = false
    #if DEBUG
        var didStartWalkSignIn = false
    #endif
    private(set) var signInFailure: Error?
    var signInTimedOut: Bool { (signInFailure as? URLError)?.code == .timedOut }
    /// True until a start has read the library of the device and asked the server for changes.
    private(set) var isStarting = true
    /// Whether the listener set the classical filter of this server and user with Continue.
    private(set) var isFilterSet = false
    /// Whether the listener still picks a first composer after Continue. Only a sign-in without a library asks for it.
    private var picksFirstComposer = false
    /// A signed-in account without a saved step needs its retained library checked before Onboarding can open.
    private(set) var needsOnboardingDecision = false
    /// The page that Onboarding hands over: the app opens on it, with the Library behind it.
    private(set) var firstPage: Page?
    /// Covers and lookups start only for what the set filter lets through (ADR 0059). True once the index follows it.
    @ObservationIgnored private var startsLookups = false
    /// True while a finger scrubs the timeline or the position bar. The rows of the player stay still until it
    /// lifts.
    var isScrubbing = false

    let library: Library
    private(set) var recordingOrder: RecordingOrder
    /// Listening notes share the device file with the favourites (ADR 0013).
    private(set) var notes: ListeningNotes
    /// Recent searches share the device file too; they never reach the server.
    private(set) var recentSearches: RecentSearches
    let tracks: TrackStore
    let covers = CoverArt.Cache()
    let pictures: ImageStore
    let albumArt: ImageStore
    let albumCovers: AlbumCovers
    let playback: PlaybackSession
    /// Every rule about online, offline and server trouble reads it.
    let connection: ServerConnection
    /// Stay Offline: Klassik does not try the server until the listener turns it off, also after a restart.
    var staysOffline: Bool {
        get { connection.staysOffline }
        set { if !retired { connection.staysOffline = newValue } }
    }
    /// What of the library plays without the server. It follows the index and the complete tracks on the device.
    private(set) var onThisIPhone = OnThisIPhone.nothing
    /// The timeline and the mini player show while an item is in playback; the page insets follow them.
    var showsTimeline: Bool { playback.item != nil }
    /// The state of everything that a picture of this tab can show, with `page` on top of its stack.
    func tabContent(of tab: AppTab, page: Page?) -> TabPictures.Content {
        TabPictures.Content(
            of: tab, page: page, indexVersion: library.indexVersion, starredSongs: library.starredSongs,
            listener: listener.file.data,
            now: TabPictures.Now(
                item: playback.item?.id, movement: playback.movement, playingWork: playingWork?.id,
                chronology: chronology.left, status: statusLine, offline: displayedOffline, onThisIPhone: onThisIPhone))
    }
    /// The work of the audible track, also inside an album of several composers.
    var playingWork: WorkIndex.Work? { library.index.work(playing: playback.item, song: playback.coverSong) }
    let enrichment: Enrichment
    let pullSync = PullSync()
    /// The first pass of the lookups and covers, for the status line.
    let lookups: LookupProgress
    /// The restart of the person pass after a full sync. It waits for the pass that runs.
    private var sweepRestart: Task<Void, Never>?
    let people: PersonFactsStore
    let sweep: PersonSweep
    let articles: WorkArticles
    let swipes: SwipeSettings
    let tips: TipDesk
    @ObservationIgnored var requestDataReset: @MainActor () throws -> Void = { throw CancellationError() }
    /// The pictures of the tabs can show listening data, so they go with it.
    @ObservationIgnored var listeningDataDeleted: (@MainActor () -> Void)?
    /// The Library rows share the device file too.
    private(set) var libraryRows: LibraryRows
    let chronology: ChronologyPlace
    @ObservationIgnored private var reconnectSync: Task<Void, Never>?
    @ObservationIgnored private var lookupConnectionWasOffline = false
    /// The login of the sample server. Nil when the build holds none.
    let sampleServer: ServerCredentials?
    private let store: CredentialStore
    private let defaults: UserDefaults
    private let listener: ListenerData
    private var retired = false
    @ObservationIgnored private let formerOrders = NSHashTable<RecordingOrder>.weakObjects()

    /// Downloads load through the system's background session, so they continue while Klassik is suspended.
    static let backgroundLoad: TrackStore.BackgroundLoad = { song, client in
        try await BackgroundDownloads.shared.load(song.id, from: client)
    }

    private static func makeTrackStore() -> TrackStore {
        #if DEBUG
            if LaunchArgument.foregroundDownloads.isSet() {
                return TrackStore()
            }
            if LaunchArgument.slowMusic.isSet() {
                return TrackStore(
                    transport: SlowMusic.transport, background: backgroundLoad,
                    backgroundProgress: { BackgroundDownloads.shared.bytes(of: $0, from: $1) })
            }
        #endif
        return TrackStore(
            background: backgroundLoad,
            backgroundProgress: { BackgroundDownloads.shared.bytes(of: $0, from: $1) })
    }

    var client: SubsonicClient? {
        guard !retired else { return nil }
        return credentials.map { SubsonicClient(credentials: $0, connection: connection) }
    }
    /// The client for work that starts only while the listener lets Klassik reach the server.
    private var allowedClient: SubsonicClient? { connection.allowsRequests ? client : nil }

    init(
        store: CredentialStore = CredentialStore(), library: Library = Library(),
        listener: ListenerData = ListenerData(), defaults: UserDefaults = .standard,
        trackStore: TrackStore? = nil, albumCovers: AlbumCovers? = nil, enrichment: Enrichment? = nil,
        people: PersonFactsStore? = nil,
        pictures: ImageStore = .pictures, albumArt: ImageStore = .albumArt,
        sampleServer: ServerCredentials? = SampleServer.login(in: Bundle.main.infoDictionary),
        nowPlaying: any NowPlayingCenter = MPNowPlayingInfoCenter.default(),
        remoteCommands: MPRemoteCommandCenter? = .shared()
    ) {
        self.store = store
        self.sampleServer = sampleServer
        self.defaults = defaults
        self.pictures = pictures
        self.albumArt = albumArt
        chronology = ChronologyPlace(defaults: defaults)
        swipes = SwipeSettings(defaults: defaults)
        tips = TipDesk.forLaunch(defaults: defaults)
        self.listener = listener
        self.library = library
        let resetsServer = LaunchArgument.resetServer.isSet()
        if resetsServer { defaults.removeObject(forKey: Setting.staysOffline.rawValue) }
        let connection = ServerConnection(defaults: defaults)
        self.connection = connection
        recordingOrder = RecordingOrder(library: library)
        notes = ListeningNotes(store: nil)
        recentSearches = RecentSearches(store: nil)
        libraryRows = LibraryRows(file: ListenerFile(store: nil), defaults: defaults)
        tracks = trackStore ?? Self.makeTrackStore()
        let albumCovers = albumCovers ?? AlbumCovers(store: albumArt)
        self.albumCovers = albumCovers
        playback = PlaybackSession(
            engine: GaplessEngine.forApp(tracks: tracks), store: tracks, defaults: defaults, connection: connection,
            nowPlaying: nowPlaying, remoteCommands: remoteCommands)
        lookups = LookupProgress(defaults: defaults)
        let enrichment = enrichment ?? .forLaunch(library: library) { connection.dataMode != .offline }
        self.enrichment = enrichment
        let people = people ?? .forLaunch()
        self.people = people
        let pictureStore = pictures
        sweep = PersonSweep(
            store: people, isConnectionGood: { connection.dataMode != .offline && connection.suitsLongRuns },
            pictures: { portrait, old in
                await PortraitLoader.keep(
                    portrait, replacing: old, screen: PortraitLoader.deviceScreen, store: pictureStore)
            },
            hasPicture: { portrait in
                await pictureStore.loaded()
                return PortraitLoader.isKept(portrait, store: pictureStore)
            })
        articles = WorkArticles(
            service: people.service, cacheURL: people.folder.appending(path: "work-articles/articles.json"),
            identity: { enrichment.cache.identity(of: $0) }, reach: { WorkArticles.Reach(connection) })
        // UI tests start from the Welcome page.
        if resetsServer {
            PlaybackHistory.resetPendingQueues(in: defaults)
            store.clear()
            store.forgetAccounts()
            SavedServerAnswer(defaults: defaults).clear()
            library.clear()
            Library.removeFilters(from: defaults)
            tracks.clearAll()
            albumArt.clear()
            albumCovers.clear()
            pictures.clear()
            enrichment.clear()
            people.clear()
            articles.clear()
            defaults.removeObject(forKey: Setting.legacyLibraryRows.rawValue)
            chronology.clear()
        }
        credentials = store.load().map { recognized($0) }
        // An account of an older build is not in the list yet.
        if let credentials { store.remember(credentials) }
        serverInfo = savedServerInfo()
        let playback = playback
        library.projectedPlays = { [weak playback] songs in playback?.projectedPlays(over: songs) ?? [] }
        library.confirmPlays = { [weak playback] songs in playback?.confirmPlays(in: songs) }
        playback.onPlay = { [weak library] id in library?.localPlay(id) }
        playback.playContext = { [weak library] id in library?.playContext(id) ?? (nil, nil) }
        updateServer()
        tips.isHeld = { [weak self] in self?.isScrubbing == true || SystemPresentation.isUp }
        tips.isOtherPresentationUp = { SystemPresentation.isOtherUp }
        followOnThisIPhone()
        tracks.loaded = { song, file, playing in
            albumCovers.inspect(song, file: file)
            // Playback fetches its cover in Low Data Mode too (ADR 0059).
            if playing { albumCovers.request(song, playback: true) }
        }
        library.classicalChanged = { [weak self] covers in
            if self?.isStarting == false { self?.skipFirstComposerWithoutOne() }
            self?.moveNotes()
            self?.moveDownloads()
            self?.albumCovers.plan(covers)
            self?.loadArticles()
        }
        let covers = albumCovers
        playback.lockScreen.coverImage = { song in await covers.playbackImage(for: song) }
        playback.lockScreen.coverKey = { song in covers.candidates(for: song).first }
        followPlayingCover()
        followPlayingWork()
        followWorkIdentities()
        lookupConnectionWasOffline = connection.dataMode == .offline
        connection.onAnswer = { [weak self] in self?.resumeDownloads() }
        connection.onChoice = { [weak self] in self?.offlineChoiceChanged() }
        connection.onPath = { [weak self] in self?.networkPathChanged() }
        #if DEBUG
            if LaunchArgument.slowFirstAnswer.isSet() {
                SubsonicClient.beginSlowFirstAnswer()
                connection.report(URLError(.networkConnectionLost))
            }
            if LaunchArgument.noNetwork.isSet() {
                connection.networkChanged(to: ServerConnection.Network(satisfied: false))
            } else if LaunchArgument.meteredNetwork.isSet() {
                connection.networkChanged(to: ServerConnection.Network(expensive: true))
            } else {
                connection.follow()
            }
        #else
            connection.follow()
        #endif
        // No build reads the URL cache folder of the pictures, so its space goes back to the device.
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: .cachesDirectory.appending(path: "Portraits"))
        }
    }

    /// The track store starts nothing while the data mode is offline.
    private func resumeDownloads() {
        if let client { tracks.resumeDownloads(client: client) }
    }

    private func offlineChoiceChanged() {
        guard !retired else { return }
        pullSync.reset()
        albumCovers.networkAllowed = allowsLookups
        guard connection.allowsRequests else {
            reconnectSync?.cancel()
            lookupConnectionChanged()
            return
        }
        lookupConnectionChanged(start: .requested)
        synchronizeAfterReconnect()
        Task { await start() }
    }

    private func networkPathChanged() {
        tracks.networkPathChanged()
        lookupConnectionChanged()
        guard connection.dataMode != .offline else { return }
        resumeDownloads()
        keepAlbumArt()
        sweepPeople()
        synchronizeAfterReconnect()
        Task { await checkForChanges() }
    }

    /// The system players show the kept cover of what plays. A cover that arrives or changes for that song
    /// replaces the one they show.
    private func followPlayingCover() {
        withObservationTracking {
            if let song = playback.coverSong {
                _ = albumCovers.candidates(for: song)
                _ = albumCovers.arrival(for: song)
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.playback.lockScreen.coverChanged()
                self.followPlayingCover()
            }
        }
    }

    private func lookupConnectionChanged(start: Enrichment.Start = .automatic) {
        let offline = connection.dataMode == .offline
        guard offline != lookupConnectionWasOffline else { return }
        lookupConnectionWasOffline = offline
        if offline {
            enrichment.connectionLost()
            sweep.stop()
            return
        }
        guard allowsLookups else { return }
        sweepPeople()
        let account = credentials
        let generation = enrichment.generation
        Task {
            guard account == credentials, generation == enrichment.generation, allowsLookups,
                connection.dataMode != .offline
            else { return }
            await enrichment.enrich(library.index, start: start)
        }
    }

    /// Apart from the cover: a new library changes the work, and the players need no new cover for that.
    private func followPlayingWork() {
        withObservationTracking {
            enrichment.preferPlayingWork(playingWork?.id)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.followPlayingWork() }
        }
    }

    /// A MusicBrainz answer or a choice of the listener can name the work of an article.
    private func followWorkIdentities() {
        withObservationTracking {
            _ = enrichment.cache
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.retired else { return }
                self.articles.identitiesChanged()
                self.followWorkIdentities()
            }
        }
    }

    /// The value is built once for each change of the index or of the complete tracks, not once for each row.
    private func followOnThisIPhone() {
        let index = library.index
        onThisIPhone = withObservationTracking {
            _ = library.indexVersion
            return OnThisIPhone(index: index, tracks: tracks.offline)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.followOnThisIPhone() }
        }
        library.update(onThisIPhone: onThisIPhone)
    }

    /// How long a pull to refresh in Diagnostics waits for the server. The calls go on after it.
    static let refreshLimit: Duration = .seconds(15)
    /// The waits before each new try after a reconnect. The path can report a connection before the server
    /// answers, so the first send can fail although the device is back online.
    static let reconnectRetries: [Duration] = [.seconds(2), .seconds(5), .seconds(15)]

    /// A new path cancels the tries of the last one, so only one chain of tries runs.
    private func synchronizeAfterReconnect() {
        reconnectSync?.cancel()
        let order = recordingOrder
        let playback = playback
        let account = credentials
        reconnectSync = Task { [weak self] in
            await Self.synchronizeAfterReconnect(
                order: order,
                listening: { [weak self] in
                    guard let self, !Task.isCancelled, self.credentials == account else { return }
                    await self.restoreQueueIfReady()
                    guard !Task.isCancelled, self.credentials == account else { return }
                    await playback.synchronizeListeningData()
                },
                isUnreachable: {
                    ServerTrouble.worst([order.serverTrouble, playback.listeningTrouble]) == .unreachable
                })
        }
    }

    /// Favourites need `refresh`, not `synchronize`: the connection may have been down while another device
    /// changed a star, and only a read picks that up. Both run at once. A send without an answer tries again after
    /// each wait of `retries`; without `isUnreachable`, only the favourites decide.
    static func synchronizeAfterReconnect(
        order: RecordingOrder,
        listening: @escaping @MainActor () async -> Void,
        isUnreachable: (@MainActor () -> Bool)? = nil,
        retries: [Duration] = reconnectRetries
    ) async {
        let unreachable = isUnreachable ?? { order.serverTrouble == .unreachable }
        await synchronizeOnce(order: order, listening: listening)
        for wait in retries {
            guard unreachable() else { return }
            do { try await Task.sleep(for: wait) } catch { return }
            await synchronizeOnce(order: order, listening: listening)
        }
    }

    private static func synchronizeOnce(order: RecordingOrder, listening: @escaping @MainActor () async -> Void) async {
        async let favouritesDone: Void = order.refresh()
        async let listeningDone: Void = listening()
        _ = await (favouritesDone, listeningDone)
    }

    /// Pull to refresh in Diagnostics: the server check and the send of the changes that wait run side by side.
    /// A pull without a result is not a fix, so the waiting changes go too. True when the work ended within `limit`.
    static func refreshServer(
        check: @escaping @MainActor () async -> Void,
        order: RecordingOrder,
        listening: @escaping @MainActor () async -> Void,
        limit: Duration = refreshLimit
    ) async -> Bool {
        await wait(atMost: limit) {
            async let checked: Void = check()
            async let synchronized: Void = synchronizeOnce(order: order, listening: listening)
            _ = await (checked, synchronized)
        }
    }

    /// Waits for `work`, but not longer than `limit`, so a spinner always ends. The work goes on after the limit.
    /// True when the work ended in time.
    static func wait(atMost limit: Duration, for work: @escaping @MainActor () async -> Void) async -> Bool {
        let race = Race()
        return await withCheckedContinuation { continuation in
            let timer = Task { @MainActor in
                try? await Task.sleep(for: limit)
                race.end(continuation, false)
            }
            Task { @MainActor in
                await work()
                timer.cancel()
                race.end(continuation, true)
            }
        }
    }

    /// Diagnostics: the pull and Check Again. A server that does not answer in time gives one quiet error.
    func refreshDiagnostics() async {
        let order = recordingOrder
        let playback = playback
        let ended = await Self.refreshServer(
            check: { await self.check() }, order: order,
            listening: { await playback.synchronizeListeningData() })
        if !ended { record(URLError(.timedOut)) }
    }

    /// Welcome can remove the data of all accounts only while nobody is signed in.
    var canDeleteDataFromWelcome: Bool {
        credentials == nil && (store.hasStoredAccounts || people.hasComposers || library.hasStoredFilters)
    }

    /// The step of Onboarding that the listener comes to, also after a restart. Nil: the app.
    var onboarding: OnboardingStep? {
        if credentials == nil { return .welcome }
        if needsOnboardingDecision { return nil }
        if !isFilterSet { return .filter }
        return picksFirstComposer ? .composer : nil
    }

    /// Sign In: checks the login, then reads the library, which the Classical Filter page needs. Returns the error text
    /// if the server rejects the login.
    func signIn(_ login: ServerCredentials) async -> String? {
        let candidate = recognized(login)
        // Back from the Classical Filter page and forward again: nothing changed, so the page needs no server.
        if candidate == credentials, library.syncedAt != nil { return nil }
        if let error = await connect(candidate) { return error }
        if onboarding == .filter { await readLibrary() }
        return nil
    }

    /// Onboarding has no Settings or Go Online link. The Library has its own offline action.
    var canRetryLibraryRead: Bool { onboarding != nil || !staysOffline }

    func readLibrary() async {
        guard canRetryLibraryRead else { return }
        if onboarding != nil { staysOffline = false }
        await start()
        await library.waitForRefresh()
    }

    /// Try the Sample Server: signs in and reads the library. All of its music is classical, so the default filter
    /// counts as set, and the first composer comes next. A failure signs out again and returns its text, because
    /// Welcome is the page to try again.
    func trySampleServer() async -> String? {
        guard !retired, let sample = sampleServer.map({ recognized($0) }) else { return nil }
        if let error = await connect(sample) { return error }
        guard !retired else { return nil }
        if !isFilterSet {
            defaults.set(true, forKey: Setting.firstComposer.key(of: sample))
            defaults.set(true, forKey: Setting.classicalFilterSet.key(of: sample))
            picksFirstComposer = true
            isFilterSet = true
        }
        guard onboarding == .composer, let client else { return nil }
        isStarting = true
        await library.load(for: sample)
        await library.syncIfChanged(with: client)
        await library.waitForRefresh()
        guard credentials == sample else { return nil }
        isStarting = false
        if library.syncedAt == nil {
            let error = library.syncError ?? ""
            leaveSampleServer()
            return L("Sync failed: \(error)")
        }
        // A library that Connect read before is not published again here.
        skipFirstComposerWithoutOne()
        return nil
    }

    /// Back from the first composer to Welcome. The queue, the favourites, the notes and the plays stay on the device
    /// for the next visit. A sync can end the step first, and the listener is then in the app and stays signed in.
    func leaveSampleServer() {
        guard credentials?.isSample == true, onboarding == .composer else { return }
        sweep.stop()
        articles.stop()
        signOut()
    }

    /// A listener can type the login of the sample server on Connect too, and it is the same shared account.
    private func recognized(_ login: ServerCredentials) -> ServerCredentials {
        store.recognized(login, sample: sampleServer)
    }

    /// The favourite changes that wait for the server. Those of the sample server wait for nothing: they stay here.
    var waitingFavourites: [DeviceStore.FavouriteChange] {
        credentials?.isSample == true ? [] : recordingOrder.pendingChanges
    }

    /// Continue on the Classical Filter page. The next `start` begins the covers and the lookups.
    func setFilter() async {
        guard let listener = credentials else { return }
        // The first composers come from the index, which follows an edit later than the page.
        if picksFirstComposer { await library.filterSettled() }
        guard await library.hasClassicalAlbum(), listener == credentials else { return }
        defaults.set(true, forKey: Setting.classicalFilterSet.key(of: listener))
        isFilterSet = true
        skipFirstComposerWithoutOne()
    }

    /// Back from the first composer to the Classical Filter. The listener edits the filter again, so the covers and
    /// the lookups wait for the next Continue, and a restart comes back to that page.
    func reopenFilter() {
        guard let credentials, onboarding == .composer else { return }
        defaults.removeObject(forKey: Setting.classicalFilterSet.key(of: credentials))
        isFilterSet = false
        startsLookups = false
        albumCovers.networkAllowed = false
        sweep.stop()
        articles.stop()
        enrichment.stop()
    }

    /// The end of Onboarding: the Library opens, with the chosen page on its stack.
    func openLibrary(at page: Page? = nil) {
        guard let credentials else { return }
        defaults.removeObject(forKey: Setting.firstComposer.key(of: credentials))
        firstPage = page
        picksFirstComposer = false
    }

    /// Without a composer in a loaded library there is nothing to pick.
    private func skipFirstComposerWithoutOne() {
        if onboarding == .composer, library.syncedAt != nil, library.index.composers.isEmpty { openLibrary() }
    }

    /// Sign-out keeps the steps of an account, but it removes the library. A listener who comes back to an empty app
    /// thus takes the same steps as a new one. `credentials` reads the steps, so this runs before a change of them.
    private func restartOnboarding(of account: ServerCredentials) {
        defaults.removeObject(forKey: Setting.classicalFilterSet.key(of: account))
        defaults.set(true, forKey: Setting.firstComposer.key(of: account))
    }

    /// Whether the login is for another server or user. Its downloads and its library then leave the device.
    func isAnotherAccount(_ candidate: ServerCredentials) -> Bool {
        credentials.map { !$0.isSameAccount(as: candidate) } ?? false
    }

    /// Returns the error text if the server rejects the login; nothing changes then.
    func connect(_ login: ServerCredentials) async -> String? {
        guard !retired else { return nil }
        signInFailure = nil
        let candidate = recognized(login)
        do {
            let info = try await SubsonicClient(credentials: candidate).ping()
            guard !retired else { return nil }
            if isAnotherAccount(candidate) { signOut() }
            let isNew = credentials == nil
            if isNew { restartOnboarding(of: candidate) }
            credentials = candidate
            if needsOnboardingDecision { await readKeptLibrary() }
            guard !retired else { return nil }
            serverInfo = info
            serverReached = true
            lastCheck = .now
            do { try store.save(candidate) } catch { record(error) }
            // Sign-out removed the library, and only the server can bring it back.
            if isNew { staysOffline = false }
            return nil
        } catch {
            signInFailure = error
            record(error)
            if case SubsonicError.server(code: SubsonicError.wrongLogin, message: _) = error {
                return L("Sign-in failed: the server refused the username or password.")
            }
            return L("Sign-in failed: \(error.localizedDescription)")
        }
    }

    /// Why changes of the listener wait on this iPhone, or why music stopped loading: favourites, scrobbles, the
    /// play queue and playback together.
    var serverTrouble: ServerTrouble? {
        ServerTrouble.worst([recordingOrder.serverTrouble, playback.listeningTrouble, connection.playbackTrouble])
    }

    /// Offline or not, and why (ADR 0061).
    var displayedOffline: OfflineState { connection.displayedOffline }
    var immediateOffline: OfflineState { connection.immediateOffline }

    func cannotPlay(_ recording: WorkIndex.Recording) -> Bool {
        immediateOffline.isOffline && !onThisIPhone.hasAny(recording)
    }

    func cannotStartQueue(with recording: WorkIndex.Recording) -> Bool {
        playback.item == nil && cannotPlay(recording)
    }

    /// Shows the cached library at once, then checks the server and syncs again.
    /// Then looks up the works on MusicBrainz and the persons on Wikidata, side by side.
    /// Before Continue it ends with the sync. The queue waits for the end of Onboarding, which shows no player. A
    /// listener who chose a first composer still has the first recording before them, so the queue waits for the next
    /// launch. Its timeline would also take the turn of the tips on those pages.
    func start() async {
        guard !retired, let credentials, let client else { return }
        isStarting = true
        defer { isStarting = false }
        tracks.resumeDownloads(client: client)
        await readKeptLibrary()
        guard credentials == self.credentials else { return }
        await openLookups()
        guard credentials == self.credentials else { return }
        sweepPeople()
        await restoreQueueIfReady()
        guard connection.allowsRequests else {
            skipFirstComposerWithoutOne()
            return
        }
        await check()
        // Sign In can change the account during a wait, and the old one must not sync into the new library.
        guard credentials == self.credentials else { return }
        await library.syncIfChanged(with: client)
        await library.waitForRefresh()
        guard credentials == self.credentials else { return }
        isStarting = false
        skipFirstComposerWithoutOne()
        guard allowsLookups else { return }
        placeUnplacedNotes()
        keepAlbumArt()
        await recordingOrder.refresh()
        // The listener can go back to the Classical Filter during the wait.
        guard credentials == self.credentials, allowsLookups else { return }
        await Self.enrich(library.index, enrichment: enrichment, sweep: sweep)
    }

    /// The cache of an older installation is proof that the listener already has a library.
    func readKeptLibrary() async {
        guard !retired, let credentials else { return }
        await library.load(for: credentials)
        guard credentials == self.credentials, needsOnboardingDecision, library.hasLookedForCache else { return }
        if library.syncedAt != nil {
            defaults.set(true, forKey: Setting.classicalFilterSet.key(of: credentials))
            isFilterSet = true
        } else {
            restartOnboarding(of: credentials)
            picksFirstComposer = true
        }
        needsOnboardingDecision = false
    }

    /// The server queue waits until the library is known and the guided first recording is no longer ahead.
    private func restoreQueueIfReady() async {
        guard let client, !needsOnboardingDecision, library.hasLookedForCache, onboarding == nil,
            firstPage == nil, connection.allowsRequests || !client.keepsQueue || playback.hasPendingQueue,
            !LaunchArgument.resetServer.isSet()
        else { return }
        await playback.restoreQueue { library.album($0) }
    }

    /// Whether covers, people and works may load: the filter is set, and Stay Offline is off.
    private var allowsLookups: Bool { !retired && startsLookups && connection.allowsRequests }

    /// Lets the covers and the lookups start when the filter is set. An edit just before Continue can still build the
    /// index, and nothing may load for an album that the filter keeps out.
    private func openLookups() async {
        guard !retired, isFilterSet, !startsLookups else { return }
        let listener = credentials
        await library.filterSettled()
        guard !retired, isFilterSet, listener == credentials else { return }
        startsLookups = true
        albumCovers.networkAllowed = allowsLookups
    }

    /// Starts the Wikidata pass over the persons, then runs the MusicBrainz pass beside it (ADR 0042). The person
    /// pass reads the names in the tags only, so it does not wait for MusicBrainz.
    static func enrich(_ index: WorkIndex, enrichment: Enrichment, sweep: PersonSweep) async {
        start(sweep, over: index)
        await enrichment.enrich(index, start: .automatic)
    }

    /// A change of the fallback language: the saved texts of people and works load again in the background. A change of
    /// the app language restarts the app, and the first pass after the start finds the stale texts.
    func textLanguagesChanged() {
        sweepPeople()
    }

    /// Starts the background passes over the persons and the work articles of the library, or hands new ones to the
    /// passes that run.
    func sweepPeople() {
        guard allowsLookups else { return }
        Self.start(sweep, over: library.index)
        loadArticles()
    }

    /// Starts the pass over the work articles, or gives the pass that runs the works of the library as it is now.
    private func loadArticles() {
        guard allowsLookups else { return }
        articles.start(WorkArticles.works(of: library.index))
    }

    private static func start(_ sweep: PersonSweep, over index: WorkIndex) {
        let people = PersonSweep.people(of: index)
        sweep.invalidateStaleTexts()
        sweep.start(people)
        // Without this, the first sync would find the people of the empty library done.
        if index.albums.isEmpty { sweep.forgetCounts() }
    }

    /// The pass that the system starts while Klassik is in the background. It ends when the pass ends or the
    /// system takes the time away.
    func sweepPeopleInBackground() async {
        if library.index.albums.isEmpty { await readKeptLibrary() }
        guard !Task.isCancelled else { return }
        await openLookups()
        guard !Task.isCancelled else { return }
        sweepPeople()
        await sweep.finish()
        // After an expiry, the articles can run again for the open app, and the ended task must not wait for them.
        guard !Task.isCancelled else { return }
        await articles.finish()
    }

    /// Starts the pass that keeps the cover of every classical album disc on the device (ADR 0059). A full sync
    /// fetches every cover again and keeps each old one until its replacement is stored.
    func keepAlbumArt(full: Bool = false) {
        guard credentials != nil, allowsLookups else { return }
        albumCovers.keepAll(full: full)
    }

    /// Foreground and reconnect: asks the server whether the library changed, and syncs only if it did.
    /// It runs quietly: a failed check leaves the server status to say so.
    func checkForChanges() async {
        guard library.hasLookedForCache, !needsOnboardingDecision, let client = allowedClient else { return }
        let before = library.syncedAt
        let account = credentials
        let generation = enrichment.generation
        await Self.checkForChanges(library: library, client: client)
        guard library.syncedAt != before, account == credentials, generation == enrichment.generation, allowsLookups
        else {
            return
        }
        keepAlbumArt()
        await Self.enrich(library.index, enrichment: enrichment, sweep: sweep)
    }

    static func checkForChanges(library: Library, client: SubsonicClient) async {
        await library.syncIfChanged(with: client)
    }

    /// Pull to refresh: the full sync of ADR 0059 reads the library again and refreshes every cover.
    func fullSync() async {
        guard let client = allowedClient else { return }
        await library.sync(with: client)
        keepAlbumArt(full: true)
        // A running pass takes in the new people now. The next pass asks again for what this one leaves open.
        if sweep.isRunning { sweepPeople() }
        sweepRestart = Task {
            await sweep.finish()
            sweepPeople()
            sweepRestart = nil
        }
    }

    /// Pull to refresh on the Library tab. It returns at once, so that the refresh control shows only while the finger
    /// pulls. The status line then names the steps.
    func pullToRefresh() async {
        Task { await pull() }
    }

    /// The pull names the foreground steps, then briefly describes any background work.
    private func pull() async {
        await pullSync.pull(
            library: library,
            sync: {
                if self.immediateOffline.isOffline {
                    guard let client = self.client else { throw URLError(.notConnectedToInternet) }
                    do {
                        try await client.probe()
                        self.serverReached = true
                        self.lastCheck = .now
                    } catch {
                        self.serverReached = false
                        self.record(error)
                        throw error
                    }
                    if let reason = self.immediateOffline.line {
                        throw PullSync.Blocked(reason: reason)
                    }
                    self.synchronizeAfterReconnect()
                }
                guard self.allowedClient != nil else { throw URLError(.notConnectedToInternet) }
                await self.fullSync()
            },
            background: { await self.backgroundSync() })
    }

    private func backgroundSync() async -> Bool {
        if allowsLookups {
            let account = credentials
            let generation = enrichment.generation
            Task {
                guard account == credentials, generation == enrichment.generation, allowsLookups else { return }
                await enrichment.enrich(library.index)
            }
        }
        // Let the work lookup start before checking whether background work remains.
        await Task.yield()
        let isRunning = albumCovers.isFetching || sweepRestart != nil || sweep.isRunning || enrichment.isBusy
        if isRunning { lookups.showCurrent() }
        return isRunning
    }

    /// What the Library tab has to show.
    enum LibraryState { case unknown, reading, missing, ready }

    /// A library without a track is unknown until the app has looked for the file of the last sync. Then the server
    /// has to send it: the read runs, or it ended without one.
    var libraryState: LibraryState {
        if !library.songs.isEmpty { return .ready }
        guard library.hasLookedForCache else { return .unknown }
        return library.isSyncing || isStarting ? .reading : .missing
    }

    /// The pill names the read, but offline it has the cause and the choice. The page then names the read.
    var showsLibraryReadStatus: Bool {
        libraryState == .missing || (libraryState == .reading && (displayedOffline.isOffline || statusLine == nil))
    }

    /// The line under the title of Library and Chronology. A sync that starts on its own stays quiet, except the one
    /// that fills an empty Library.
    var statusLine: StatusLineContent? {
        let isFirstRead = pullSync.phase == .idle && libraryState == .reading
        return StatusLineContent.of(
            sync: isFirstRead ? .syncing : pullSync.phase, step: library.syncStep, received: library.received,
            lookup: lookups.job, offline: displayedOffline)
    }

    /// How far the passes are. Nil without a library.
    var lookupReading: LookupReading? {
        guard library.syncedAt != nil, !library.classical.isEmpty else { return nil }
        func people(_ kind: Person.Kind) -> LookupJob.State {
            .people(
                sweep.state, isRunning: sweep.isWorking(on: kind), suitsLongRuns: connection.suitsLongRuns, now: .now)
        }
        let reading = LookupReading(jobs: [
            LookupJob(kind: .composers, count: sweep.counts[.composer], state: people(.composer)),
            LookupJob(kind: .performers, count: sweep.counts[.performer], state: people(.performer)),
            LookupJob(
                kind: .works, count: enrichment.count,
                state: .works(
                    isRunning: enrichment.progress?.source == .musicBrainz,
                    hasFailed: enrichment.musicBrainzFailed)),
            LookupJob(
                kind: .workDates, count: enrichment.wikidataCount,
                state: .works(
                    isRunning: enrichment.datesRunning, hasFailed: enrichment.wikidataFailed,
                    waitsFor: .workDates)),
            LookupJob(
                kind: .covers, count: albumCovers.count,
                state: .covers(
                    isRunning: albumCovers.isFetching, isConstrained: connection.network.constrained,
                    isUnanswered: albumCovers.isUnanswered),
                owesMore: !albumCovers.isChecked),
        ])
        return reading.paused(by: immediateOffline)
    }

    func check() async {
        guard let client = allowedClient, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            let info = try await client.ping()
            guard client.credentials == credentials else { return }
            serverInfo = info
            serverReached = true
            lastCheck = .now
        } catch {
            guard client.credentials == credentials else { return }
            serverReached = false
            record(error)
        }
    }

    func signOut() {
        guard !retired else { return }
        reconnectSync?.cancel()
        playback.server = nil
        albumCovers.signOut()
        tracks.clearAll()
        albumArt.clear()
        store.clear()
        library.clear()
        credentials = nil
        serverInfo = nil
        serverReached = nil
        lastCheck = nil
    }

    /// The one word of the connection, for Settings and the Server Connection page. Empty before the first check.
    var connectionState: String {
        if staysOffline { return L("Offline") }
        guard let serverReached else { return isChecking ? L("Checking…") : "" }
        return serverReached ? L("Connected") : L("Not reachable")
    }

    private func saveServerInfo() {
        guard !retired else { return }
        SavedServerAnswer(defaults: defaults).save(serverInfo, for: credentials?.url)
    }

    private func savedServerInfo() -> ServerInfo? {
        SavedServerAnswer(defaults: defaults).load(for: credentials?.url)
    }

    /// Retire the model before removing its stores. It can never attach to an account again.
    func retire() async {
        guard !retired else { return }
        retired = true
        reconnectSync?.cancel()
        sweepRestart?.cancel()
        connection.retire()
        tips.isOnboarding = true
        chronology.retire()
        covers.clear()
        listeningDataDeleted?()
        let orders = formerOrders.allObjects + [recordingOrder]
        for order in orders { order.retire() }
        playback.retire()
        listener.retire()
        lookups.attach(nil) { nil }
        credentials = nil
        library.classicalChanged = nil
        tracks.loaded = nil
        sweep.stop()
        articles.stop()
        enrichment.stop()
        albumCovers.networkAllowed = false
        await tracks.retire()
        await albumCovers.retire()
        await sweep.retire()
        await articles.retire()
        await enrichment.retire()
        await people.retire()
        await library.retire()
        await pictures.retire()
        await albumArt.retire()
        for order in orders { await order.finish() }
        await playback.finishRetirement()
    }

    // MARK: Data files

    /// The notes file of one recording: every movement, with the notes of the listener on it.
    func notesFile(of recording: WorkIndex.Recording, in work: WorkIndex.Work) -> Backup {
        Backup.notes(
            of: Backup.Recording(recording, of: work), notes: listener.file.data.notes[recording.id] ?? [],
            exported: .now, app: SettingsView.version)
    }

    /// Adds the notes of a file to one recording. The device file stays as it was when the file breaks a rule or
    /// describes another recording.
    func importNotes(_ data: Data, to recording: WorkIndex.Recording, in work: WorkIndex.Work) throws -> Backup.Report {
        let file = try Backup.read(data)
        var changed = listener.file.data
        let report = try file.importNotes(into: &changed, recording: Backup.Candidate(recording, of: work))
        try listener.file.save(changed)
        return report
    }

    /// The full backup of this server and user: listener data, settings and decisions about matches.
    func backupFile() -> Backup {
        Backup.device(
            listener.file.data, settings: BackupSettings.read(defaults, of: credentials),
            decisions: Backup.Decisions(people: people, enrichment: enrichment), listener: credentials,
            describe: library.index.backupRecording, exported: .now, app: SettingsView.version)
    }

    /// Reads a backup without changing anything, so that the listener confirms the restore first.
    func readBackup(_ data: Data) throws -> Backup {
        let file = try Backup.read(data)
        guard file.scope == .device else { throw BackupError.wrongScope(file.scope) }
        return file
    }

    /// Restores a full backup: the device file first, then the settings, which every module then reads again, then
    /// the decisions about matches, whose facts load in the background.
    func restore(_ file: Backup) throws -> Backup.Report {
        var changed = listener.file.data
        let report = try file.restore(into: &changed, recordings: library.index.backupCandidates)
        try listener.file.save(changed)
        if let settings = file.settings {
            BackupSettings.replace(in: defaults, of: credentials, with: settings)
            reloadSettings()
        }
        if let decisions = file.decisions {
            decisions.restore(into: people, enrichment: enrichment)
            if allowsLookups {
                let account = credentials
                let generation = enrichment.generation
                Task {
                    guard account == credentials, generation == enrichment.generation, allowsLookups else { return }
                    await Self.enrich(library.index, enrichment: enrichment, sweep: sweep)
                }
            }
        }
        openListenerFile()
        Task { await recordingOrder.refresh() }
        // The listener's matches give works a MusicBrainz ID.
        loadArticles()
        return report
    }

    /// The modules that hold a setting in memory read it again.
    private func reloadSettings() {
        AccentChoice.shared.reload()
        swipes.reload()
        playback.reloadSettings()
        library.reloadFilter()
        let fallback = TextFallback(stored: defaults.string(forKey: Setting.textFallback.rawValue))
        if fallback != Localization.shared.fallbackSetting { Localization.shared.select(fallback: fallback) }
    }

    /// Runs on every new index, before a page can show or save a note on it.
    private func moveNotes() {
        var changed = listener.file.data
        changed.moveNotes(in: library.index)
        // A refused write leaves the notes under their old keys, and the next index tries again.
        try? listener.file.save(changed)
    }

    /// Runs on every new index, so that a page shows the download of a recording under its ID.
    private func moveDownloads() {
        tracks.moveDownloads(in: library.index)
    }

    /// Notes of a file whose recording a sync brought to this server leave the unplaced list.
    private func placeUnplacedNotes() {
        guard !listener.file.data.unplaced.isEmpty, !library.index.albums.isEmpty else { return }
        var changed = listener.file.data
        Backup.placeUnplaced(in: &changed, recordings: library.index.backupCandidates)
        // A refused write leaves the notes in the list, and the next sync tries again.
        try? listener.file.save(changed)
    }

    /// The playback session reaches the server through the saved login. Sign-out opens no file and keeps the
    /// file of the listener on the device.
    private func updateServer() {
        guard !retired else { return }
        covers.clear()
        followLookups()
        isFilterSet = credentials.map { defaults.bool(forKey: Setting.classicalFilterSet.key(of: $0)) } ?? false
        picksFirstComposer = credentials.map { defaults.bool(forKey: Setting.firstComposer.key(of: $0)) } ?? false
        needsOnboardingDecision = credentials != nil && !isFilterSet && !picksFirstComposer
        firstPage = nil
        startsLookups = false
        albumCovers.networkAllowed = false
        albumCovers.attach(credentials)
        playback.server = client
        let file = listener.attach(credentials)
        // Each UI walk must start with the same local favourites.
        if LaunchArgument.resetServer.isSet() { try? file.delete() }
        openListenerFile()
    }

    /// The counts of another account say nothing about this one.
    private func followLookups() {
        let account = credentials.map { ImageStore.name(CoverArt.account($0)) }
        if account != lookups.account {
            pullSync.reset()
            sweep.forgetCounts()
            articles.stop()
            enrichment.stop()
        }
        lookups.attach(account) { [weak self] in self?.lookupReading }
    }

    /// The modules that keep listener data share the one copy of the device file.
    private func openListenerFile() {
        formerOrders.add(recordingOrder)
        var favourites: (any FavouriteServer)? = client
        #if DEBUG
            // The UI walk reads the fixture library but cannot reach the server for a star.
            if LaunchArgument.offlineFavourites.isSet(), let client {
                favourites = OfflineFavourites(client: client)
            }
        #endif
        recordingOrder = RecordingOrder(library: library, file: listener.file, server: favourites)
        notes = ListeningNotes(file: listener.file)
        recentSearches = RecentSearches(file: listener.file)
        libraryRows = LibraryRows(file: listener.file, defaults: defaults)
    }

    private func record(_ error: Error) {
        lastError = error.localizedDescription
        lastErrorDate = .now
    }
}

/// The steps of Onboarding that the app keeps. Connect stands between them and saves nothing.
enum OnboardingStep {
    case welcome, filter, composer
}

/// The first of two results wins; the second finds the continuation spent.
@MainActor private final class Race {
    private var ended = false

    func end(_ continuation: CheckedContinuation<Bool, Never>, _ result: Bool) {
        guard !ended else { return }
        ended = true
        continuation.resume(returning: result)
    }
}
