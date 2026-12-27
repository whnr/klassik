import Foundation
import Observation

/// The whole library of one server, cached on the device. Klassik builds its own index from this copy.
@MainActor @Observable
final class Library {
    private(set) var songs: [Song] = []
    private(set) var classical: [Song] = []
    /// What the filter lets through. After an edit of the filter it changes before `classical` and `index` do.
    private(set) var totals = ClassicalFilter.Totals()
    /// The covers follow the classical part of the library (ADR 0059).
    @ObservationIgnored var classicalChanged: (@MainActor (CoverPlan) -> Void)?
    private(set) var index = WorkIndex()
    /// Counts the changes of the index, so a search can follow a rebuild.
    private(set) var indexVersion = 0
    /// The songs with a star: the server's stars with the changes that wait over them. A star change sets only this
    /// and `songs`, because a rebuild of the index holds the main actor under the tap (ADR 0052). The songs inside
    /// the index keep the stars of the last rebuild, so favourite state reads this set.
    private(set) var starredSongs: Set<String> = []
    @ObservationIgnored private var otherAlbumCache: [WorkIndex.Album]?
    /// The search over the index. It builds off the main actor when the index changes, before anyone types.
    @ObservationIgnored private var searchBuild: Task<Search, Never>?
    /// The search terms of the index for the filter sheet. They build off the main actor, so the first tap on Filters
    /// never waits. An edit of the classical filter changes them together with the index. After a sync, the sheet
    /// keeps the terms of the last index until the build is done.
    private(set) var searchFilters = SearchFilters(index: WorkIndex())
    @ObservationIgnored private var onThisIPhone = OnThisIPhone.nothing

    func update(onThisIPhone: OnThisIPhone) {
        self.onThisIPhone = onThisIPhone
        searchFilters.update(onThisIPhone: onThisIPhone)
    }
    /// Whether `searchFilters` holds the terms of a loaded library. Until then, a sheet must not say "0 recordings"
    /// or that a kind has no term. The index of an account without a finished sync is empty, and so are its terms.
    var hasSearchFilters: Bool { syncedAt != nil && builtSearchFilters }
    /// Whether `searchFilters` holds the terms of the current index.
    private var builtSearchFilters = false
    @ObservationIgnored private var filtersBuild: Task<Void, Never>?
    /// The last real change: the time of the last full sync.
    private(set) var syncedAt: Date?
    /// The server answered a sync with no track. No edit of the filter can then let an album through.
    var hasNoMusic: Bool { syncedAt != nil && songs.isEmpty }
    /// The last successful check of the server's change marker, or the last sync.
    private(set) var checkedAt: Date?
    private(set) var isSyncing = false
    /// A failed pull line ends at the next actual sync, including one that starts on its own.
    @ObservationIgnored var syncStarted: (@MainActor () -> Void)?
    @ObservationIgnored private(set) var isChecking = false
    @ObservationIgnored private var refreshWaiters: [CheckedContinuation<Void, Never>] = []
    /// Goes up when the library of a listener leaves. A read or a sync that still runs for that listener then changes
    /// nothing.
    @ObservationIgnored private var generation = 0
    /// Tracks received so far in the running sync.
    private(set) var received = 0
    /// The step of the running sync, for the line that a pull shows.
    private(set) var syncStep: SyncStep?
    enum SyncStep: Equatable, Sendable { case reading, applyingFilter, saving }
    private(set) var syncError: String?
    /// The pull's failed line promises unchanged data. A cache error after showing new data cannot make that promise.
    private(set) var syncFailure: String?
    /// What the server reported at the last sync. If it is the same at the next start, nothing changed.
    private var marker: String?

    /// The classical filter of this server and user. A change keeps it on the device at once; the totals and the index
    /// follow off the main actor.
    var filter: ClassicalFilter {
        get { chosenFilter ?? defaultFilter }
        set {
            guard newValue != filter else { return }
            let probe = FilterProbe.begin()
            defer { FilterProbe.end("edit", probe) }
            chosenFilter = newValue
            if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: storedFilterKey) }
            applyFilter()
        }
    }
    /// The filter that the listener chose. Nil follows the default.
    private var chosenFilter: ClassicalFilter?
    /// The default follows the genres of the library.
    private(set) var defaultFilter = ClassicalFilter.standard(for: [])
    /// What each part of the filter does. It follows an edit together with `totals`.
    private(set) var filterSteps = ClassicalFilter.Steps()
    /// How many albums have each tag of the tagging guide. It follows the songs and the filter with `filterSteps`, so
    /// the guide opens with its counts. Nil without a synced library.
    private(set) var tagCounts: [GuideTag: TaggingGuide.Count]?
    /// The tags of the whole server library. They build off the main actor when the songs change.
    @ObservationIgnored private var albumTags: Task<ClassicalFilter.AlbumTags, Never>?
    /// The running count after a change of the filter or of the songs, and the rebuild after a change of the filter.
    @ObservationIgnored private(set) var filterBuild: Task<Void, Never>?

    /// Brings the default back, which follows the genres of the library again.
    func restoreDefaultFilter() {
        defaults.removeObject(forKey: storedFilterKey)
        choose(nil)
    }

    private func choose(_ filter: ClassicalFilter?) {
        let old = self.filter
        chosenFilter = filter
        if self.filter != old { applyFilter() }
    }

    /// The terms that the Classical Filter page lists, with their albums. The count runs off the main actor, so neither
    /// typing nor a tap waits for it. Nil when no synced library is here.
    func filterChoices(
        in scope: ClassicalFilter.Scope, narrowing: String, joining: Int?
    ) async -> [ClassicalFilter.Choice]? {
        let filter = filter
        guard let tags = await albumTags?.value else { return nil }
        return await Task.detached(priority: .userInitiated) {
            tags.choices(in: scope, narrowing: narrowing, of: filter, joining: joining)
        }.value
    }

    /// The albums that the count of a tag lacks, by title. They build off the main actor.
    func albums(without tag: GuideTag) async -> [WorkIndex.Album] {
        let songs = songs
        let filter = filter
        return await Task.detached(priority: .userInitiated) {
            TaggingGuide(songs: songs, filter: filter).albums(without: tag)
        }.value
    }

    /// The index of a large library takes seconds, so an edit of the filter never waits for it. The totals come first.
    /// A newer edit or a sync ends the build: both cancel it on the main actor, where its results arrive. The index
    /// waits for its search terms, because terms of another index give Search the wrong results.
    private func applyFilter() {
        filterBuild?.cancel()
        let filter = filter
        let songs = songs
        let tags = albumTags
        let priority = FilterProbe.utilityBuild ? TaskPriority.utility : .userInitiated
        filterBuild = Task.detached(priority: priority) { [weak self] in
            let startPriority = Task.currentPriority.rawValue
            let scanStart = FilterProbe.stamp()
            let classical = filter.classical(songs)
            let totals = ClassicalFilter.Totals(of: classical)
            let scan = FilterProbe.Span(name: "detached-scan priority=\(startPriority)", start: scanStart, end: FilterProbe.stamp())
            let steps = await tags?.value.steps(of: filter) ?? ClassicalFilter.Steps()
            let countsPriority = Task.currentPriority.rawValue
            await self?.finishFilter {
                if FilterProbe.active { FilterProbe.spans.append(scan) }
                $0.totals = totals
                $0.filterSteps = steps
            }
            let guideStart = FilterProbe.stamp()
            let tagCounts = TaggingGuide(songs: songs, filter: filter).counts
            let guide = FilterProbe.Span(name: "detached-guide priority=\(countsPriority)", start: guideStart, end: FilterProbe.stamp())
            await self?.finishFilter {
                if FilterProbe.active { FilterProbe.spans.append(guide) }
                $0.tagCounts = tagCounts
            }
            let indexStart = FilterProbe.stamp()
            let indexPriority = Task.currentPriority.rawValue
            // The only error is the cancel, and nobody waits for a build that a newer one replaces.
            guard let index = try? WorkIndex(songs: classical, checkpoint: { try Task.checkCancellation() }) else {
                return
            }
            let filters = SearchFilters(index: index)
            // Cancellation is the only error, and a superseded plan has no reader.
            guard
                let covers = try? CoverPlan(
                    classical: classical, library: songs, checkpoint: { try Task.checkCancellation() })
            else { return }
            let build = FilterProbe.Span(name: "detached-index priority=\(indexPriority)", start: indexStart, end: FilterProbe.stamp())
            await self?.finishFilter {
                if FilterProbe.active { FilterProbe.spans.append(build) }
                $0.publish(classical, index: index, filters: filters, covers: covers)
            }
        }
    }

    /// Returns when `classical` and `index` follow the filter.
    func filterSettled() async {
        while let build = filterBuild {
            await build.value
            if build == filterBuild { return }
        }
    }

    /// Whether the filter lets an album through. It reads the filter itself, because the totals follow an edit later.
    func hasClassicalAlbum() async -> Bool {
        let filter = filter
        let songs = songs
        return await Task.detached(priority: .userInitiated) { !filter.classical(songs).isEmpty }.value
    }

    private func finishFilter(_ change: @MainActor @Sendable (Library) -> Void) {
        let probe = FilterProbe.begin()
        defer { FilterProbe.end("finishFilter", probe) }
        guard !Task.isCancelled else { return }
        change(self)
    }

    /// Shows a new classical part of the library with its index. Without `filters`, the search terms follow later.
    private func publish(
        _ classical: [Song], index: WorkIndex, filters: SearchFilters? = nil, covers: CoverPlan? = nil
    ) {
        let probe = FilterProbe.begin()
        defer { FilterProbe.end("publication", probe) }
        let old = (songs: self.classical, index: self.index, filters: searchFilters)
        self.classical = classical
        self.index = index
        // Freeing a large index takes time too, so it happens off the main actor.
        Task.detached(priority: .utility) { withExtendedLifetime(old) {} }
        indexVersion += 1
        otherAlbumCache = nil
        searchBuild = Self.buildSearch(index)
        filtersBuild?.cancel()
        if let filters { show(filters) } else { buildFilters() }
        classicalChanged?(covers ?? CoverPlan(classical: classical, library: songs))
    }

    /// Reads the tags of new songs and counts the steps of the filter and the tags of the guide in them.
    private func countAlbums() {
        let songs = songs
        let filter = filter
        let tags = Task.detached(priority: .userInitiated) { ClassicalFilter.AlbumTags(songs) }
        albumTags = tags
        filterBuild = Task.detached(priority: .userInitiated) { [weak self] in
            let steps = await tags.value.steps(of: filter)
            await self?.finishFilter { $0.filterSteps = steps }
            let tagCounts = TaggingGuide(songs: songs, filter: filter).counts
            await self?.finishFilter { $0.tagCounts = tagCounts }
        }
    }

    /// The albums that the filter keeps out of the index. Built when first read, because few pages need them.
    var otherAlbums: [WorkIndex.Album] {
        if let otherAlbumCache { return otherAlbumCache }
        let classicalKeys = Set(index.albums.flatMap(\.keys))
        let built = WorkIndex.albums(of: songs.filter { !classicalKeys.contains($0.albumKey) })
        otherAlbumCache = built
        return built
    }

    /// The results for a text over the current index. The search runs off the main actor, so typing never waits.
    func results(for text: String) async -> Search.Results {
        let build = searchBuild ?? Self.buildSearch(index)
        searchBuild = build
        let search = await build.value
        return await Task.detached(priority: .userInitiated) { search.results(for: text) }.value
    }

    private static func buildSearch(_ index: WorkIndex) -> Task<Search, Never> {
        Task.detached(priority: .utility) { Search(index: index) }
    }

    /// A build that a newer index overtakes keeps its result out of `searchFilters`. The build has the priority of a
    /// tap, because the open sheet and the Library page wait for its terms: a busy device can hold up utility work
    /// for many seconds.
    private func buildFilters() {
        builtSearchFilters = false
        let index = index
        let version = indexVersion
        filtersBuild = Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) { SearchFilters(index: index) }.value
            guard let self, !Task.isCancelled, self.indexVersion == version else { return }
            self.show(built)
        }
    }

    /// Shows the search terms of the current index.
    private func show(_ filters: SearchFilters) {
        let probe = FilterProbe.begin()
        defer { FilterProbe.end("showSearchFilters", probe) }
        var current = filters
        current.update(onThisIPhone: onThisIPhone)
        searchFilters = current
        builtSearchFilters = true
    }

    /// An album of the index, else one that the filter keeps out of it.
    func album(_ key: String) -> WorkIndex.Album? {
        index.album(key) ?? otherAlbums.first { $0.keys.contains(key) }
    }

    /// The albums on the server. Kept, because the Classical Filter page reads it at each edit and a count reads every
    /// track.
    private(set) var albumCount = 0
    var classicalAlbumCount: Int { Set(classical.map(\.albumKey)).count }
    /// The tracks that the classical filter keeps out.
    var otherTrackCount: Int { max(0, songs.count - classical.count) }

    private var owner: (server: URL, username: String)?
    private let cacheURL: URL
    private let defaults: UserDefaults
    @ObservationIgnored private(set) var cacheWrite: Task<Void, Never>?
    @ObservationIgnored private var pendingStars: [String: Bool] = [:]
    /// The setting that holds the classical filter in a backup. The device holds one filter for each server and user.
    nonisolated static let filterKey = "library.classicalFilter"
    nonisolated static func deviceFilterKey(of listener: ServerCredentials?) -> String {
        listener.map { "\(filterKey).\($0.url.absoluteString)|\($0.username)" } ?? filterKey
    }
    /// Whether the listener set the filter of a server and user with Continue. The key starts with `filterKey`, so
    /// `removeFilters` removes it too.
    nonisolated static func filterSetKey(of listener: ServerCredentials) -> String {
        "\(filterKey)Set.\(listener.url.absoluteString)|\(listener.username)"
    }
    /// Whether a listener who signed in through Onboarding still picks a first composer. An update of the app sets
    /// nothing, so a listener who knows the app never sees the step. `removeFilters` removes this key too.
    nonisolated static func firstComposerKey(of listener: ServerCredentials) -> String {
        "\(filterKey)FirstComposer.\(listener.url.absoluteString)|\(listener.username)"
    }
    /// Where the filter of the current listener is kept.
    @ObservationIgnored private var storedFilterKey = Library.filterKey
    static let pageSize = 500

    init(
        cacheURL: URL = .applicationSupportDirectory.appending(path: "library.json"), defaults: UserDefaults = .standard
    ) {
        self.cacheURL = cacheURL
        self.defaults = defaults
        chosenFilter = storedFilter()
    }

    /// Nil when the listener chose no filter. A filter of another form gives the default too: no version converts one.
    private func storedFilter() -> ClassicalFilter? {
        defaults.data(forKey: storedFilterKey).flatMap { try? JSONDecoder().decode(ClassicalFilter.self, from: $0) }
    }

    /// Reads the classical filter again after a restore wrote it.
    func reloadFilter() {
        choose(storedFilter())
    }

    /// Reads the classical filter of a server and user. The songs of that listener are shown after it.
    private func openFilter(of listener: ServerCredentials) {
        let key = Self.deviceFilterKey(of: listener)
        guard key != storedFilterKey else { return }
        storedFilterKey = key
        chosenFilter = storedFilter()
    }

    /// Forgets the filter of every server and user.
    nonisolated static func removeFilters(from defaults: UserDefaults) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(filterKey) {
            defaults.removeObject(forKey: key)
        }
    }

    /// Loads the cache if it belongs to this server and user.
    func load(for credentials: ServerCredentials) async {
        openFilter(of: credentials)
        guard songs.isEmpty else { return }
        let url = cacheURL
        let generation = generation
        let cache = await Task.detached { try? LibraryCache.read(from: url) }.value
        guard generation == self.generation, let cache, cache.server == credentials.url,
            cache.username == credentials.username, songs.isEmpty
        else { return }
        owner = (cache.server, cache.username)
        // An older cache lacks fields that a sync fills, so it syncs even when the server did not change.
        marker = cache.isCurrent ? cache.marker : nil
        show(cache.songs, syncedAt: cache.syncedAt)
    }

    /// Syncs only if the server changed since the last sync. A star by another app does not count as a change.
    /// A check that cannot reach the server ends without a sync and without an error: the server status shows it.
    /// A running sync or check makes this call do nothing.
    func syncIfChanged(with client: SubsonicClient) async {
        guard !isSyncing, !isChecking else { return }
        guard !songs.isEmpty, let known = marker else { return await sync(with: client) }
        isChecking = true
        let generation = generation
        defer {
            if generation == self.generation {
                isChecking = false
                finishRefreshWaiters()
            }
        }
        guard let current = try? await client.changeMarker(), generation == self.generation else { return }
        if SubsonicClient.isSameLibrary(known: known, current: current) {
            checkedAt = .now
        } else {
            await sync(with: client)
        }
    }

    /// The start needs the index from a check or sync that another caller began.
    func waitForRefresh() async {
        guard isChecking || isSyncing else { return }
        await withCheckedContinuation { refreshWaiters.append($0) }
    }

    private func finishRefreshWaiters() {
        guard !isChecking, !isSyncing else { return }
        let waiters = refreshWaiters
        refreshWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    /// The time of a check after the last change, when it found no change.
    var unchangedCheck: Date? {
        guard let syncedAt, let checkedAt, checkedAt > syncedAt else { return nil }
        return checkedAt
    }

    /// The Diagnostics row for a check that found no change. A suspended app can show a day-old check, so it carries the date.
    var unchangedCheckRow: String? {
        unchangedCheck.map { L("Checked \($0.localized(date: .abbreviated, time: .standard)), no changes") }
    }

    /// The line under the Library page.
    var statusText: String? {
        if let syncError { return syncError }
        if isSyncing { return L("Syncing… \(received) tracks") }
        guard let syncedAt else { return L("Not synced.") }
        if let unchangedCheck {
            return L("Checked \(unchangedCheck.localizedRelative()), no changes.")
        }
        return L("Synced \(syncedAt.localizedRelative()).")
    }

    func sync(with client: SubsonicClient) async {
        guard !isSyncing else { return }
        isSyncing = true
        syncStarted?()
        received = 0
        syncFailure = nil
        syncStep = .reading
        let generation = generation
        defer {
            if generation == self.generation {
                isSyncing = false
                syncStep = nil
                finishRefreshWaiters()
            }
        }
        do {
            // Read before the pages, so that a change during the sync shows at the next start.
            let marker = try? await client.changeMarker()
            let songs = try await Self.fetchAll { offset in
                let page = try await client.songs(offset: offset, count: Self.pageSize)
                guard generation == self.generation else { throw CancellationError() }
                self.received += page.count
                return page
            }
            self.marker = marker
            owner = (client.credentials.url, client.credentials.username)
            openFilter(of: client.credentials)
            let syncedAt = Date.now
            // The rebuild of the index holds the main actor, so the line must draw its step first.
            syncStep = .applyingFilter
            await Task.yield()
            guard generation == self.generation else { return }
            show(songs, syncedAt: syncedAt)
            checkedAt = syncedAt
            let cache = LibraryCache(
                server: client.credentials.url, username: client.credentials.username, syncedAt: syncedAt,
                songs: self.songs, marker: marker)
            syncError = nil
            syncStep = .saving
            await enqueueCache(cache).value
        } catch {
            guard generation == self.generation else { return }
            syncFailure = error.localizedDescription
            syncError = error.localizedDescription
        }
    }

    /// Follows a star or unstar of the server, so the index changes without a new sync.
    func setStarred(_ ids: Set<String>, _ starred: Bool) {
        guard !ids.isEmpty, let owner, let syncedAt else { return }
        var changed = songs
        for index in changed.indices where ids.contains(changed[index].id) {
            changed[index].starred = starred ? ISO8601DateFormatter().string(from: .now) : nil
        }
        saveStars(changed, owner: owner, syncedAt: syncedAt)
    }

    func replaceStars(_ ids: Set<String>) {
        guard let owner, let syncedAt else { return }
        let stamp = ISO8601DateFormatter().string(from: .now)
        var changed = songs
        for index in changed.indices {
            let isSet = pendingStars[changed[index].id] ?? ids.contains(changed[index].id)
            changed[index].starred = isSet ? (changed[index].starred ?? stamp) : nil
        }
        // An unchanged refresh must not rebuild the index: the rebuild re-renders every page under a tap.
        guard changed.map(\.starred) != songs.map(\.starred) else { return }
        saveStars(changed, owner: owner, syncedAt: syncedAt)
    }

    /// Pending device choices take priority over every server snapshot (ADR 0052).
    func project(_ changes: [DeviceStore.FavouriteChange]) {
        pendingStars = [:]
        for change in changes {
            guard case .songs(let ids) = change.target else { continue }
            for id in ids { pendingStars[id] = change.isSet }
        }
        replaceStars(Set(songs.filter { $0.starred != nil }.map(\.id)))
    }

    private func saveStars(_ songs: [Song], owner: (server: URL, username: String), syncedAt: Date) {
        self.songs = songs
        starredSongs = Self.starred(songs)
        let cache = LibraryCache(
            server: owner.server, username: owner.username, syncedAt: syncedAt, songs: self.songs, marker: marker)
        enqueueCache(cache)
    }

    /// Cache writes and deletion follow the listener's actions without blocking the main actor.
    @discardableResult private func enqueueCache(_ cache: LibraryCache?) -> Task<Void, Never> {
        let previous = cacheWrite
        let url = cacheURL
        let task = Task {
            await previous?.value
            let failure = await Task.detached {
                do {
                    if let cache {
                        try cache.write(to: url)
                    } else if FileManager.default.fileExists(atPath: url.path) {
                        try FileManager.default.removeItem(at: url)
                    }
                    return nil as String?
                } catch { return error.localizedDescription }
            }.value
            if let failure { syncError = failure }
        }
        cacheWrite = task
        return task
    }

    func clear() {
        generation += 1
        isSyncing = false
        isChecking = false
        finishRefreshWaiters()
        syncStep = nil
        enqueueCache(nil)
        filterBuild?.cancel()
        songs = []
        starredSongs = []
        albumCount = 0
        albumTags = nil
        totals = ClassicalFilter.Totals()
        filterSteps = ClassicalFilter.Steps()
        tagCounts = nil
        storedFilterKey = Self.filterKey
        chosenFilter = nil
        defaultFilter = .standard(for: [])
        syncedAt = nil
        publish([], index: WorkIndex())
        checkedAt = nil
        syncError = nil
        syncFailure = nil
    }

    /// Requests pages until a page comes back short.
    static func fetchAll(pageSize: Int = pageSize, page: (Int) async throws -> [Song]) async throws -> [Song] {
        var songs: [Song] = []
        while true {
            let next = try await page(songs.count)
            songs += next
            if next.count < pageSize { return songs }
        }
    }

    private func show(_ songs: [Song], syncedAt: Date) {
        var songs = songs
        let stamp = ISO8601DateFormatter().string(from: .now)
        for index in songs.indices {
            if let isSet = pendingStars[songs[index].id] {
                songs[index].starred = isSet ? (songs[index].starred ?? stamp) : nil
            }
        }
        self.songs = songs
        albumCount = Set(songs.lazy.map(\.albumKey)).count
        starredSongs = Self.starred(songs)
        self.syncedAt = syncedAt
        // This list replaces what a running change of the filter reads.
        filterBuild?.cancel()
        defaultFilter = .standard(for: songs)
        let classical = filter.classical(songs)
        totals = ClassicalFilter.Totals(of: classical)
        publish(classical, index: WorkIndex(songs: classical))
        countAlbums()
    }

    private static func starred(_ songs: [Song]) -> Set<String> {
        Set(songs.lazy.filter { $0.starred != nil }.map(\.id))
    }
}

struct LibraryCache: Codable, Sendable {
    /// Goes up when a sync fills a song field that older caches lack.
    static let currentFormat = 3

    var server: URL
    var username: String
    var syncedAt: Date
    var songs: [Song]
    var marker: String?
    var format: Int? = Self.currentFormat

    var isCurrent: Bool { format == Self.currentFormat }

    static func read(from url: URL) throws -> LibraryCache {
        try JSONDecoder().decode(LibraryCache.self, from: Data(contentsOf: url))
    }

    func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

extension Library {
    /// A work and recording as the library holds them now. A queue copy can lack movements or other recordings, so
    /// favourite changes must not read it.
    func current(work: WorkIndex.Work, recording: WorkIndex.Recording) -> (
        work: WorkIndex.Work, recording: WorkIndex.Recording
    ) {
        if let live = index.work(work.id), let found = live.recordings.first(where: { $0.id == recording.id }) {
            return (live, found)
        }
        return (work, recording)
    }

    func isFavourite(_ recording: WorkIndex.Recording) -> Bool { recording.isFavourite(starred: starredSongs) }
}

extension WorkIndex.Recording {
    /// A favourite recording has a star on every track.
    func isFavourite(starred: Set<String>) -> Bool {
        !songs.isEmpty && songs.allSatisfy { starred.contains($0.id) }
    }
}
