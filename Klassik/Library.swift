import Foundation
import Observation

/// The whole library of one server, cached on the device. Klassik builds its own index from this copy.
@MainActor @Observable
final class Library {
    private(set) var songs: [Song] = []
    private(set) var classical: [Song] = [] {
        didSet {
            index = WorkIndex(songs: classical)
            indexVersion += 1
            otherAlbumCache = nil
            searchBuild = Self.buildSearch(index)
            buildFilters()
            classicalChanged?()
        }
    }
    /// The covers follow the classical part of the library (ADR 0059).
    @ObservationIgnored var classicalChanged: (@MainActor () -> Void)?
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
    /// The search terms of the index for the filter sheet. They build off the main actor when the index changes, so
    /// the first tap on Filters never waits. Until a build is done, the sheet keeps the terms of the last index.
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
    /// The last successful check of the server's change marker, or the last sync.
    private(set) var checkedAt: Date?
    private(set) var isSyncing = false
    /// A failed pull line ends at the next actual sync, including one that starts on its own.
    @ObservationIgnored var syncStarted: (@MainActor () -> Void)?
    @ObservationIgnored private(set) var isChecking = false
    /// Tracks received so far in the running sync.
    private(set) var received = 0
    /// The step of the running sync, for the line that a pull shows.
    private(set) var syncStep: SyncStep?
    enum SyncStep: Equatable, Sendable { case reading, applyingRules, saving }
    private(set) var syncError: String?
    /// The pull's failed line promises unchanged data. A cache error after showing new data cannot make that promise.
    private(set) var syncFailure: String?
    /// What the server reported at the last sync. If it is the same at the next start, nothing changed.
    private var marker: String?

    var filter: ClassicalFilter {
        didSet {
            guard filter != oldValue else { return }
            if let data = try? JSONEncoder().encode(filter) { defaults.set(data, forKey: Self.filterKey) }
            classical = filter.classical(songs)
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
        filtersBuild?.cancel()
        filtersBuild = Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) { SearchFilters(index: index) }.value
            guard let self, !Task.isCancelled, self.indexVersion == version else { return }
            var current = built
            current.update(onThisIPhone: self.onThisIPhone)
            self.searchFilters = current
            self.builtSearchFilters = true
        }
    }

    /// An album of the index, else one that the filter keeps out of it.
    func album(_ key: String) -> WorkIndex.Album? {
        index.album(key) ?? otherAlbums.first { $0.keys.contains(key) }
    }

    var albumCount: Int { Set(songs.map(\.albumKey)).count }
    var classicalAlbumCount: Int { Set(classical.map(\.albumKey)).count }
    /// The tracks that the classical filter keeps out.
    var otherTrackCount: Int { max(0, songs.count - classical.count) }

    private var owner: (server: URL, username: String)?
    private let cacheURL: URL
    private let defaults: UserDefaults
    @ObservationIgnored private(set) var cacheWrite: Task<Void, Never>?
    @ObservationIgnored private var pendingStars: [String: Bool] = [:]
    nonisolated static let filterKey = "library.filter.rules"
    static let pageSize = 500

    init(
        cacheURL: URL = .applicationSupportDirectory.appending(path: "library.json"), defaults: UserDefaults = .standard
    ) {
        self.cacheURL = cacheURL
        self.defaults = defaults
        filter = Self.storedFilter(defaults)
    }

    private static func storedFilter(_ defaults: UserDefaults) -> ClassicalFilter {
        defaults.data(forKey: filterKey).flatMap { try? JSONDecoder().decode(ClassicalFilter.self, from: $0) }
            ?? ClassicalFilter()
    }

    /// Reads the classical filter again after a restore wrote it.
    func reloadFilter() {
        filter = Self.storedFilter(defaults)
    }

    /// Loads the cache if it belongs to this server and user.
    func load(for credentials: ServerCredentials) async {
        let url = cacheURL
        let cache = await Task.detached { try? LibraryCache.read(from: url) }.value
        guard let cache, cache.server == credentials.url, cache.username == credentials.username, songs.isEmpty else {
            return
        }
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
        defer { isChecking = false }
        guard let current = try? await client.changeMarker() else { return }
        if SubsonicClient.isSameLibrary(known: known, current: current) {
            checkedAt = .now
        } else {
            await sync(with: client)
        }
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
        defer {
            isSyncing = false
            syncStep = nil
        }
        do {
            // Read before the pages, so that a change during the sync shows at the next start.
            let marker = try? await client.changeMarker()
            let songs = try await Self.fetchAll { offset in
                let page = try await client.songs(offset: offset, count: Self.pageSize)
                self.received += page.count
                return page
            }
            self.marker = marker
            owner = (client.credentials.url, client.credentials.username)
            let syncedAt = Date.now
            // The rebuild of the index holds the main actor, so the line must draw its step first.
            syncStep = .applyingRules
            await Task.yield()
            show(songs, syncedAt: syncedAt)
            checkedAt = syncedAt
            let cache = LibraryCache(
                server: client.credentials.url, username: client.credentials.username, syncedAt: syncedAt,
                songs: self.songs, marker: marker)
            syncError = nil
            syncStep = .saving
            await enqueueCache(cache).value
        } catch {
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
        enqueueCache(nil)
        songs = []
        starredSongs = []
        classical = []
        syncedAt = nil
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
        starredSongs = Self.starred(songs)
        self.syncedAt = syncedAt
        classical = filter.classical(songs)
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
