import Foundation
import Observation

protocol FavouriteServer: Sendable {
    /// Stars or unstars one target.
    func setStar(_ target: FavouriteTarget, isSet: Bool) async throws
    func getStarred() async throws -> Starred
}

struct Starred: Decodable, Sendable {
    var song: [Song]?
    var artist: [Song.Artist]?
    var album: [Album]?
}

extension SubsonicClient: FavouriteServer {
    func getStarred() async throws -> Starred {
        guard let stars = try await get("getStarred2").starred2 else { throw SubsonicError.notSubsonic }
        return stars
    }
}

/// Owns favourite state and every choice of a work's reference recording (ADR 0013).
@MainActor @Observable
final class RecordingOrder {
    struct Row: Identifiable {
        var recording: WorkIndex.Recording
        var reason: String?
        var isFavourite: Bool
        /// True when the reason names a favourite performer. The order of the rows reads this, not the text.
        var byPerformer = false
        var id: String { recording.id }
    }

    struct Favourite: Identifiable {
        var work: WorkIndex.Work
        var recording: WorkIndex.Recording
        var id: String { recording.id }
    }

    var favouriteWorks: [WorkIndex.Work] {
        library.index.composers.flatMap(\.works).filter { isFavourite($0) }
    }

    var favouriteRecordings: [Favourite] {
        library.index.composers.flatMap(\.works).flatMap { work in
            rows(of: work).filter(\.isFavourite).map { Favourite(work: work, recording: $0.recording) }
        }
    }

    var favouriteAlbums: [WorkIndex.Album] {
        library.index.albums.filter { isFavourite($0) }
    }

    /// Favourite recordings without a composer, by album. A favourite album already stands for its own.
    var favouriteUncreditedParts: [WorkIndex.UncreditedPart] {
        let starred = library.starredSongs
        let favourites = Set(favouriteAlbums.map(\.id))
        return library.index.uncreditedParts { $0.isFavourite(starred: starred) }
            .filter { !favourites.contains($0.id) }
    }

    var favouriteComposers: [WorkIndex.Composer] {
        library.index.composers.filter { isFavourite(person: $0.name) }
    }

    var favouritePerformers: [WorkIndex.Performer] {
        library.index.performers.filter { isFavourite(person: $0.name) }
    }

    /// What the favourites come from. Every read compares it, so a view that reads them follows each part.
    private struct FavouritesKey: Equatable {
        var indexVersion: Int
        var playVersion: Int
        var starredSongs: Set<String>
        var works: Set<String>
        var albums: Set<String>
        var artists: [Song.Artist]
    }

    @ObservationIgnored private var builtFavourites: (key: FavouritesKey, value: LibraryPage.Favourites)?

    /// Every favourite for Library. Library reads them on each draw, so they are built once for each change.
    var favourites: LibraryPage.Favourites {
        let key = FavouritesKey(
            indexVersion: library.indexVersion, playVersion: library.playVersion,
            starredSongs: library.starredSongs, works: data.favouriteWorks,
            albums: albums, artists: artists.all)
        if let builtFavourites, builtFavourites.key == key { return builtFavourites.value }
        let value = LibraryPage.Favourites(
            composers: favouriteComposers, performers: favouritePerformers, albums: favouriteAlbums,
            works: favouriteWorks, recordings: favouriteRecordings, uncredited: favouriteUncreditedParts)
        builtFavourites = (key, value)
        return value
    }

    /// The favourite marks as Search reads them, without a walk over the index.
    var favouriteMarks: Search.Favourites {
        .init(works: data.favouriteWorks, people: artists.names, albums: albums)
    }

    var favouriteCount: Int {
        favouriteWorks.count + favouriteRecordings.count + favouriteAlbums.count
            + favouriteUncreditedParts.count + favouriteComposers.count + favouritePerformers.count
    }

    var pendingChanges: [DeviceStore.FavouriteChange] { data.pendingFavourites }

    func title(of change: DeviceStore.FavouriteChange) -> String {
        switch change.target {
        case .songs(let ids):
            return ids.map { id in library.songs.first { $0.id == id }?.title ?? id }.joined(separator: ", ")
        case .album(let id): return library.index.albums.first { $0.tracks.first?.albumId == id }?.title ?? id
        case .artist(let artist): return artist.name
        case .work(let id): return library.index.work(id)?.title ?? id
        }
    }

    private let library: Library
    private let file: ListenerFile
    private let server: (any FavouriteServer)?
    private var data: DeviceStore.Data { file.data }
    /// The favourite people, and their names, which a page asks for each person that it shows.
    private struct Artists: Equatable {
        let all: [Song.Artist]
        let names: Set<String>

        init(_ all: [Song.Artist] = []) {
            self.all = all
            names = Set(all.map(\.name))
        }
    }

    private var artists = Artists()
    private var albums: Set<String> = []
    /// A failure of the device file. Server failures never show here: they set `serverTrouble`.
    var error: String?
    var loadError: String? { file.loadError }
    private(set) var refreshError: String?
    /// Why changes wait, after the last call to the server. It is nil when the server took every change.
    private(set) var serverTrouble: ServerTrouble?
    private var retired = false
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var sending: [UUID: Task<Void, Never>] = [:]

    convenience init(library: Library, store: DeviceStore? = nil, server: (any FavouriteServer)? = nil) {
        self.init(library: library, file: ListenerFile(store: store), server: server)
    }

    init(library: Library, file: ListenerFile, server: (any FavouriteServer)? = nil) {
        self.library = library
        self.file = file
        self.server = server
        albums = data.favouriteAlbums
        artists = Artists(data.favouriteArtists)
        library.project(data.pendingFavourites)
    }

    func isFavourite(_ target: FavouriteTarget) -> Bool {
        switch target {
        case .songs(let ids): !ids.isEmpty && ids.allSatisfy(library.starredSongs.contains)
        case .album(let id): isFavourite(album: id)
        case .artist(let artist): isFavourite(person: artist.name)
        case .work(let id): data.favouriteWorks.contains(id)
        }
    }

    func isFavourite(_ work: WorkIndex.Work) -> Bool { isFavourite(.work(work.id)) }

    func isFavourite(album id: String) -> Bool { albums.contains(id) }

    func isFavourite(_ album: WorkIndex.Album) -> Bool { album.isFavourite(starred: albums) }

    /// A composer or performer is a favourite when the server stars the artist of that name (ADR 0013).
    func isFavourite(person name: String) -> Bool { artists.names.contains(name) }

    /// The songs of a recording as the library holds them now.
    func target(of recording: WorkIndex.Recording, in work: WorkIndex.Work) -> FavouriteTarget {
        .songs(library.current(work: work, recording: recording).recording.songs.map(\.id))
    }

    /// The artist of a composer or performer. Nil without an ID from the server: a Wikidata ID cannot be starred.
    func target(person name: String) -> FavouriteTarget? {
        let artist = library.index.artists[name] ?? artists.all.first { $0.name == name && !$0.id.isEmpty }
        return artist.map(FavouriteTarget.artist)
    }

    func rows(of work: WorkIndex.Work) -> [Row] {
        let live = library.index.work(work.id) ?? work
        return live.recordings.map { recording in
            var reason: String?
            var byPerformer = false
            let isFavourite = library.isFavourite(recording)
            if !isFavourite {
                let names = recording.performerNames.filter { artists.names.contains($0) }
                let ids = recording.songs.flatMap { $0.contributors ?? [] }
                    .filter { [.conductor, .performer].contains($0.typedRole) }
                    .map(\.artist.id)
                let performer = artists.all.first { ids.contains($0.id) }?.name ?? names.first
                if let performer {
                    reason = L("Favourite performer: \(performer)")
                    byPerformer = true
                } else if recording.songs.contains(where: { $0.albumId.map(albums.contains) == true }) {
                    reason = L("Favourite album: \(recording.album)")
                }
            }
            return Row(recording: recording, reason: reason, isFavourite: isFavourite, byPerformer: byPerformer)
        }.sorted { left, right in
            func tier(_ row: Row) -> Int {
                if row.isFavourite { return 0 }
                if row.byPerformer { return 1 }
                return row.reason == nil ? 3 : 2
            }
            let a = tier(left)
            let b = tier(right)
            if a != b { return a < b }
            let x = left.recording.year ?? Int.min
            let y = right.recording.year ?? Int.min
            if x != y { return x > y }
            return left.id < right.id
        }
    }

    /// The two lists of the work page, each in the order of `rows(of:)`. With `separatingPartial`, recordings that
    /// hold only part of the work go to the second list; without it, the second list is empty.
    func lists(
        of work: WorkIndex.Work, separatingPartial: Bool = ComposerWorks.separatesPartial
    ) -> (recordings: [Row], partial: [Row]) {
        let all = rows(of: work)
        guard separatingPartial else { return (all, []) }
        return (all.filter { !$0.recording.isPartial }, all.filter(\.recording.isPartial))
    }

    /// The first recording of the main list, else the first partial one. Offline, prefer one on this iPhone.
    func reference(
        of work: WorkIndex.Work, separatingPartial: Bool = ComposerWorks.separatesPartial,
        onThisIPhone: OnThisIPhone? = nil
    )
        -> WorkIndex.Recording?
    {
        let lists = lists(of: work, separatingPartial: separatingPartial)
        if let onThisIPhone,
            let local = (lists.recordings + lists.partial).first(where: { onThisIPhone.isWhole($0.recording) })
        {
            return local.recording
        }
        return (lists.recordings.first ?? lists.partial.first)?.recording
    }

    func toggle(_ target: FavouriteTarget) async {
        await begin(target)?()
    }

    /// Changes a favourite at once. The device keeps the change before the server hears of it, and a failed server
    /// call never takes it back (ADR 0052). The returned call sends it. It is nil when nothing goes to the server.
    func begin(_ target: FavouriteTarget) -> (@MainActor () async -> Void)? {
        let isSet = !isFavourite(target)
        let change = DeviceStore.FavouriteChange(target: target, isSet: isSet)
        guard change == nil || server != nil else { return nil }
        var changed = data
        // Stars from a read that the device could not write are only in memory.
        changed.favouriteAlbums = albums
        changed.favouriteArtists = artists.all
        changed.mark(target, isSet: isSet)
        if let change { changed.queue(change) }
        guard save(changed) else { return nil }
        albums = changed.favouriteAlbums
        artists = Artists(changed.favouriteArtists)
        guard change != nil else { return nil }
        return { [self] in await synchronize() }
    }

    /// Sends the changes that wait, then reads all stars. The server is right, except for a change that still waits.
    func refresh() async {
        await serially {
            await self.sendQueue()
            await self.readStars()
        }
    }

    /// Sends the changes that wait. A tap calls it, and so does the app when the connection comes back. A failure
    /// shows no notice: the changes wait, and `serverTrouble` says why.
    func synchronize() async {
        await serially { await self.sendQueue() }
    }

    func retire() {
        retired = true
        for task in sending.values { task.cancel() }
    }

    func finish() async { await syncTask?.value }

    /// One run at a time, so that a star read cannot overtake a newer change of the listener.
    private func serially(_ run: @escaping @MainActor () async -> Void) async {
        guard !retired else { return }
        let previous = syncTask
        let id = UUID()
        let task = Task { @MainActor in
            defer { self.sending[id] = nil }
            await previous?.value
            guard !self.retired, !Task.isCancelled else { return }
            await run()
        }
        sending[id] = task
        syncTask = task
        await task.value
    }

    /// A refused change waits while other targets proceed. A connection failure also applies to all unreached changes.
    private func sendQueue() async {
        guard !retired, loadError == nil, let server else { return }
        var trouble: ServerTrouble?
        for change in data.pendingFavourites {
            // A later tap on the same target replaces a change while an earlier one is on its way.
            guard !retired, !Task.isCancelled else { return }
            guard data.pendingFavourites.contains(where: { $0.id == change.id }) else { continue }
            do {
                try await server.setStar(change.target, isSet: change.isSet)
                guard !retired else { return }
                var changed = data
                changed.pendingFavourites.removeAll { $0.id == change.id }
                save(changed, quietly: true)
            } catch {
                // A cancelled send says nothing about the server, so the last known trouble stays.
                guard let failure = ServerTrouble(error) else { return }
                trouble = failure
                if failure == .unreachable { break }
            }
        }
        serverTrouble = trouble
    }

    private func readStars() async {
        guard !retired, let server else { return }
        do {
            let stars = try await server.getStarred()
            guard !retired else { return }
            refreshError = nil
            // The library keeps the songs of changes that wait (`project`).
            library.replaceStars(Set((stars.song ?? []).map(\.id)))
            var changed = data
            changed.favouriteAlbums = Set((stars.album ?? []).map(\.id))
            changed.favouriteArtists = stars.artist ?? []
            for change in data.pendingFavourites { changed.mark(change.target, isSet: change.isSet) }
            albums = changed.favouriteAlbums
            artists = Artists(changed.favouriteArtists)
            if loadError == nil { save(changed, quietly: true) }
        } catch is SampleServer.Refusal {
            // The stars of the sample server come from other listeners. Those of this listener are on the device.
        } catch { refreshError = error.localizedDescription }
    }

    /// Writes the device file. A failure tells the listener only when a tap caused the write.
    @discardableResult
    private func save(_ changed: DeviceStore.Data, quietly: Bool = false) -> Bool {
        guard !retired else { return false }
        guard loadError == nil else {
            if !quietly { error = loadError }
            return false
        }
        guard changed != data else { return true }
        do {
            try file.save(changed)
            library.project(changed.pendingFavourites)
            return true
        } catch {
            if !quietly { self.error = error.localizedDescription }
            return false
        }
    }
}

#if DEBUG
    struct OfflineFavourites: FavouriteServer {
        let client: SubsonicClient

        func setStar(_ target: FavouriteTarget, isSet: Bool) async throws {
            throw URLError(.notConnectedToInternet)
        }
        func getStarred() async throws -> Starred { try await client.getStarred() }
    }
#endif
