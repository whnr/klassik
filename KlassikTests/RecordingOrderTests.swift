import Foundation
import Observation
import Testing

@testable import Klassik

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private final class FavouriteLibraryProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let json = #"""
            {"subsonic-response":{"status":"ok","version":"1.16.1","searchResult3":{"song":[
            {"id":"a-1","title":"Movement 1","album":"a","albumId":"a","year":2020,"genre":"Classical","displayComposer":"Fixture","works":[{"name":"Work"}]},
            {"id":"b-1","title":"Movement 1","album":"b","albumId":"b","year":1990,"genre":"Classical","displayComposer":"Fixture","works":[{"name":"Work"}]},
            {"id":"c-1","title":"Movement 1","album":"c","albumId":"c","year":2000,"genre":"Classical","displayComposer":"Fixture","works":[{"name":"Work"}],"starred":"2026-11-16"}
            ]}}}
            """#
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor private final class IndexChange {
    var seen = false
}

/// A server that takes no call until the test opens it, as a slow or hung server does.
actor SilentServer: FavouriteServer {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false
    private(set) var calls = 0

    private func hold() async {
        calls += 1
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
    }

    func open() {
        isOpen = true
        for call in waiting { call.resume() }
        waiting = []
    }

    func setStar(_ target: FavouriteTarget, isSet: Bool) async { await hold() }
    func getStarred() async -> Starred {
        await hold()
        return Starred()
    }
}

actor FavouriteFixture: FavouriteServer {
    var stars = Starred()
    var writes: [[String]] = []
    var failure: (any Error)?
    var readsFail = true
    var failures: [String: any Error] = [:]
    /// Song stars that fail as if offline before the fixture answers, as a reconnect before the server answers.
    var silentStars = 0

    static let offline = URLError(.notConnectedToInternet)
    static let refusal = SubsonicError.server(code: 50, message: "The user is not authorised")

    func configure(_ stars: Starred, failure: (any Error)? = nil, readsFail: Bool = true) {
        self.stars = stars
        self.failure = failure
        self.readsFail = readsFail
    }

    func dropStars(_ count: Int) { silentStars = count }

    func setStar(_ target: FavouriteTarget, isSet: Bool) throws {
        if case .songs(let ids) = target, isSet {
            if silentStars > 0 {
                silentStars -= 1
                throw Self.offline
            }
            if let id = ids.first, let failure = failures[id] { throw failure }
        }
        if let failure { throw failure }
        let names =
            switch target {
            case .songs(let ids): ids
            case .album(let id): ["album:" + id]
            case .artist(let artist): ["artist:" + artist.id]
            case .work(let id): ["work:" + id]
            }
        writes.append(names.map { isSet ? $0 : "-" + $0 })
    }

    func fail(_ failures: [String: any Error]) { self.failures = failures }

    func getStarred() throws -> Starred {
        if let failure, readsFail { throw failure }
        return stars
    }
}

@MainActor
struct RecordingOrderTests {
    private let credentials = ServerCredentials(
        url: URL(string: "https://music.example.org")!, username: "listener", password: "fixture")

    private func song(_ album: String, year: Int? = nil, starred: Bool = false, track: Int = 1) -> Song {
        Song(
            id: "\(album)-\(track)", title: "Movement \(track)", album: album, albumId: album,
            track: track, year: year, genres: [.init(name: "Classical")], displayComposer: "Fixture",
            contributors: [.init(role: "conductor", artist: .init(id: "person-\(album)", name: "Person \(album)"))],
            works: [.init(name: "Work")], starred: starred ? "2026-11-16" : nil)
    }

    private func library(_ songs: [Song], root: URL) async throws -> Library {
        let cache = root.appending(path: "library.json")
        try LibraryCache(server: credentials.url, username: credentials.username, syncedAt: .now, songs: songs).write(
            to: cache)
        let library = Library(cacheURL: cache, defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        await library.load(for: credentials)
        return library
    }

    private func store(_ root: URL) -> DeviceStore {
        DeviceStore(server: credentials.url, username: credentials.username, folder: root.appending(path: "listeners"))
    }

    @Test(arguments: [false, true])
    func queuedChoicesSurviveFullReloadAndFailedStarReads(loadBeforeOrder: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let songs = [song("a", year: 2020), song("b", year: 1990), song("c", year: 2000, starred: true)]
        let library = try await library(songs, root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let b = try #require(work.recordings.first { $0.album == "b" })
        let c = try #require(work.recordings.first { $0.album == "c" })
        let server = FavouriteFixture()
        await server.configure(Starred(), failure: FavouriteFixture.refusal)
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.toggle(order.target(of: b, in: work))
        await order.toggle(order.target(of: c, in: work))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FavouriteLibraryProtocol.self]
        let client = SubsonicClient(credentials: credentials, session: URLSession(configuration: configuration))
        await library.sync(with: client)
        #expect(library.syncError == nil)
        await order.refresh()
        #expect(order.refreshError != nil)
        #expect(order.isFavourite(order.target(of: b, in: work)))
        #expect(!order.isFavourite(order.target(of: c, in: work)))
        #expect(order.rows(of: work).map(\.recording.album) == ["b", "a", "c"])
        #expect(order.favouriteRecordings.map(\.recording.album) == ["b"])
        await library.cacheWrite?.value
        let cached = try LibraryCache.read(from: root.appending(path: "library.json"))
        #expect(cached.songs.first { $0.id == "b-1" }?.starred != nil)
        #expect(cached.songs.first { $0.id == "c-1" }?.starred == nil)
        try LibraryCache(server: credentials.url, username: credentials.username, syncedAt: .now, songs: songs)
            .write(to: root.appending(path: "library.json"))
        let reloaded = Library(cacheURL: root.appending(path: "library.json"))
        if loadBeforeOrder { await reloaded.load(for: credentials) }
        let relaunched = RecordingOrder(library: reloaded, store: store(root), server: server)
        if !loadBeforeOrder { await reloaded.load(for: credentials) }
        #expect(relaunched.isFavourite(relaunched.target(of: b, in: work)))
        #expect(!relaunched.isFavourite(relaunched.target(of: c, in: work)))
        #expect(relaunched.favouriteRecordings.map(\.recording.album) == ["b"])
        #expect(relaunched.rows(of: work).map(\.recording.album) == ["b", "a", "c"])
        await reloaded.cacheWrite?.value
    }

    /// A failed send shows no notice. The status says why the changes wait; no answer wins over a refusal.
    @Test(arguments: [false, true])
    func failedSendsSetOneQuietStatusAndNoNotice(stopsBeforeTap: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a"), song("b"), song("c")], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let server = FavouriteFixture()
        await server.fail([
            "a-1": FavouriteFixture.refusal, "b-1": FavouriteFixture.offline,
            "c-1": FavouriteFixture.refusal,
        ])
        let order = RecordingOrder(library: library, store: store(root), server: server)
        let a = try #require(work.recordings.first { $0.album == "a" })
        let b = try #require(work.recordings.first { $0.album == "b" })
        let c = try #require(work.recordings.first { $0.album == "c" })
        await order.toggle(order.target(of: a, in: work))
        #expect(order.serverTrouble == .refused)
        if stopsBeforeTap { _ = order.begin(order.target(of: b, in: work)) }
        await order.toggle(order.target(of: stopsBeforeTap ? c : b, in: work))
        #expect(order.serverTrouble == .unreachable)
        #expect(order.error == nil)
        #expect(try store(root).load().pendingFavourites.count == (stopsBeforeTap ? 3 : 2))
    }

    @Test func deviceFilesSeparateServersAndUsersAndSurviveReconnection() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = store(root)
        let otherUser = DeviceStore(
            server: credentials.url, username: "other", folder: root.appending(path: "listeners"))
        let otherServer = DeviceStore(
            server: URL(string: "https://other.example.org")!, username: credentials.username,
            folder: root.appending(path: "listeners"))
        let data = DeviceStore.Data(favouriteWorks: ["work"])
        try first.save(data)
        #expect(try store(root).load() == data)
        #expect(try otherUser.load() == DeviceStore.Data())
        #expect(try otherServer.load() == DeviceStore.Data())
        #expect(first.url != otherUser.url && first.url != otherServer.url)
        #expect(!first.url.lastPathComponent.contains(credentials.username))
        try first.delete()
        #expect(try first.load() == DeviceStore.Data())
    }

    @Test func ordersEveryTierAndExplainsRaisedRows() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let songs = [
            song("f1", year: 1960, starred: true), song("f2", year: 1970, starred: true),
            song("performer", year: 1950), song("album", year: 1940), song("new", year: 2025),
            song("old", year: 2000), song("unknown"),
        ]
        let library = try await library(songs, root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let server = FavouriteFixture()
        await server.configure(
            Starred(
                song: Array(songs.prefix(2)), artist: [.init(id: "person-performer", name: "Person performer")],
                album: [Album(id: "album", name: "album")]))
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.refresh()
        let rows = order.rows(of: work)
        #expect(rows.map(\.recording.album) == ["f2", "f1", "performer", "album", "new", "old", "unknown"])
        #expect(rows[2].reason == "Favourite performer: Person performer")
        #expect(rows[3].reason == "Favourite album: album")
        #expect(rows[0].reason == nil && rows[4].reason == nil)
        #expect(order.reference(of: work)?.id == rows[0].id)
        let reconnected = RecordingOrder(library: library, store: store(root))
        #expect(reconnected.reference(of: work)?.id == rows[0].id)
    }

    @Test func offlineReferenceUsesTheFirstWholeRecordingOnThisIPhone() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let songs = [
            song("favourite", year: 2020, starred: true),
            song("incomplete", year: 2010), song("incomplete", year: 2010, track: 2),
            song("local-new", year: 2000), song("local-old", year: 1990),
        ]
        let library = try await library(songs, root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let order = RecordingOrder(library: library, store: store(root))
        let local = OnThisIPhone(index: library.index, tracks: ["incomplete-1", "local-new-1", "local-old-1"])
        #expect(order.reference(of: work, onThisIPhone: local)?.album == "local-new")
        #expect(order.reference(of: work)?.album == "favourite")
    }

    /// Two lists, each in the order of the tiers. The reference recording comes from the complete list.
    @Test func partialRecordingsFormTheirOwnListAndNeverLeadThePlay() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func part(_ album: String, year: Int, starred: Bool = false) -> Song {
            var partial = song(album, year: year, starred: starred)
            partial.movements = [Song.Movement(name: "II", number: 2, count: 4)]
            return partial
        }
        let songs = [
            song("whole-old", year: 1980), song("whole-new", year: 2020),
            part("part-fav", year: 1950, starred: true), part("part-new", year: 2010),
        ]
        let library = try await library(songs, root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let order = RecordingOrder(library: library, store: store(root))
        let lists = order.lists(of: work, separatingPartial: true)
        #expect(lists.recordings.map(\.recording.album) == ["whole-new", "whole-old"])
        #expect(lists.partial.map(\.recording.album) == ["part-fav", "part-new"])
        #expect(lists.partial.first?.recording.completeness == "1 of 4 movements")
        #expect(order.reference(of: work, separatingPartial: true)?.album == "whole-new")
        let local = OnThisIPhone(index: library.index, tracks: ["part-fav-1", "whole-old-1"])
        #expect(order.reference(of: work, separatingPartial: true, onThisIPhone: local)?.album == "whole-old")
        let onlyPartial = OnThisIPhone(index: library.index, tracks: ["part-fav-1"])
        #expect(order.reference(of: work, separatingPartial: true, onThisIPhone: onlyPartial)?.album == "part-fav")
        let single = order.lists(of: work, separatingPartial: false)
        #expect(single.partial.isEmpty)
        #expect(single.recordings.map(\.recording.album) == ["part-fav", "whole-new", "part-new", "whole-old"])
        #expect(order.reference(of: work, separatingPartial: false)?.album == "part-fav")
        #expect(order.reference(of: work, separatingPartial: false, onThisIPhone: local)?.album == "part-fav")
    }

    /// The page draws `recordings`, then `partial`. A gap in the numbers makes a recording partial, and a recording
    /// without a movement total stays in the main list.
    @Test func workPageListsPartialRecordingsBelowTheOthers() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func recording(_ album: String, year: Int, numbers: [Int], count: Int?) -> [Song] {
            numbers.enumerated().map { index, number in
                var numbered = song(album, year: year, track: index + 1)
                numbered.movements = count.map { [Song.Movement(name: "M", number: number, count: $0)] }
                return numbered
            }
        }
        let songs =
            recording("gap-newest", year: 2022, numbers: [2, 3, 4], count: 3)
            + recording("whole", year: 2000, numbers: [1, 2, 3], count: 3)
            + recording("untagged", year: 1990, numbers: [1, 2], count: nil)
            + recording("short", year: 2021, numbers: [1, 2], count: 3)
        let library = try await library(songs, root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let order = RecordingOrder(library: library, store: store(root))
        let lists = order.lists(of: work, separatingPartial: true)
        #expect(lists.recordings.map(\.recording.album) == ["whole", "untagged"])
        #expect(lists.partial.map(\.recording.album) == ["gap-newest", "short"])
    }

    @Test func aWorkWithOnlyPartialRecordingsPlaysTheTopPartialOne() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var only = song("only", year: 2000)
        only.movements = [Song.Movement(name: "II", number: 2, count: 4)]
        let library = try await library([only], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let order = RecordingOrder(library: library, store: store(root))
        #expect(order.lists(of: work, separatingPartial: true).recordings.isEmpty)
        #expect(order.reference(of: work, separatingPartial: true)?.album == "only")
    }

    @Test func togglesAllTracksAndKeepsOtherFavouritesAndQueueCopiesCurrent() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library(
            [song("a", starred: true), song("b", starred: true), song("b", track: 2)], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let b = try #require(work.recordings.first { $0.album == "b" })
        let server = FavouriteFixture()
        let order = RecordingOrder(library: library, store: store(root), server: server)
        #expect(!order.isFavourite(order.target(of: b, in: work)))
        await order.toggle(order.target(of: b, in: work))
        #expect(order.rows(of: work).filter(\.isFavourite).count == 2)
        #expect(order.favouriteCount == 2)
        #expect(order.isFavourite(order.target(of: b, in: work)))
        #expect(await server.writes == [["b-1", "b-2"]])
        await order.toggle(order.target(of: b, in: work))
        #expect(!order.isFavourite(order.target(of: b, in: work)))
        #expect(order.rows(of: work).filter(\.isFavourite).map(\.recording.album) == ["a"])
        #expect(await server.writes == [["b-1", "b-2"], ["-b-1", "-b-2"]])
    }

    /// The mark and the place change before the server answers, so a tap shows its result at once.
    @Test func aFavouriteChangesStateAndPlaceBeforeTheServerAnswers() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a", year: 2001), song("b", year: 1990)], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let b = try #require(work.recordings.first { $0.album == "b" })
        let server = FavouriteFixture()
        let order = RecordingOrder(library: library, store: store(root), server: server)
        #expect(order.rows(of: work).map(\.recording.album) == ["a", "b"])
        let confirm = try #require(order.begin(order.target(of: b, in: work)))
        #expect(order.isFavourite(order.target(of: b, in: work)))
        #expect(order.rows(of: work).map(\.recording.album) == ["b", "a"])
        #expect(await server.writes.isEmpty)
        #expect(try store(root).load().pendingFavourites.map(\.target) == [.songs(["b-1"])])
        await confirm()
        #expect(await server.writes == [["b-1"]])
        #expect(try store(root).load().pendingFavourites.isEmpty)
    }

    /// A refusal keeps the mark and the change, and the next changes still go to the server (ADR 0052).
    @Test func aRefusedFavouriteKeepsItsMarkAndWaits() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let songs = [song("a", year: 2001), song("b", year: 1990)]
        let library = try await library(songs, root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let b = try #require(work.recordings.first { $0.album == "b" })
        let server = FavouriteFixture()
        await server.configure(Starred(), failure: FavouriteFixture.refusal)
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.toggle(order.target(of: b, in: work))
        #expect(order.isFavourite(order.target(of: b, in: work)))
        #expect(order.rows(of: work).map(\.recording.album) == ["b", "a"])
        #expect(order.serverTrouble == .refused)
        #expect(order.error == nil)
        #expect(try store(root).load().pendingFavourites.count == 1)
        await order.synchronize()
        #expect(order.error == nil)

        await server.configure(Starred(song: [songs[1]]))
        await order.toggle(.album("a"))
        #expect(await server.writes == [["b-1"], ["album:a"]])
        #expect(order.serverTrouble == nil)
        #expect(order.error == nil)
        #expect(try store(root).load().pendingFavourites.isEmpty)
        await order.refresh()
        #expect(order.isFavourite(order.target(of: b, in: work)))
    }

    /// Offline, every tap keeps its result and shows no notice. One status says the server is not reachable, and
    /// the next successful send clears it.
    @Test func offlineChangesStayWithOneQuietStatusUntilTheServerAnswers() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a", year: 2001), song("b", year: 1990)], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let b = try #require(work.recordings.first { $0.album == "b" })
        let server = FavouriteFixture()
        await server.configure(Starred(), failure: FavouriteFixture.offline)
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.toggle(order.target(of: b, in: work))
        #expect(order.isFavourite(order.target(of: b, in: work)))
        #expect(order.rows(of: work).map(\.recording.album) == ["b", "a"])
        #expect(order.error == nil)
        #expect(order.serverTrouble == .unreachable)
        #expect(order.serverTrouble?.status == nil)
        await order.toggle(.album("a"))
        #expect(order.isFavourite(album: "a"))
        await order.refresh()
        await order.synchronize()
        #expect(order.error == nil)
        #expect(order.serverTrouble == .unreachable)
        #expect(order.isFavourite(order.target(of: b, in: work)))
        #expect(order.isFavourite(album: "a"))
        #expect(await server.writes.isEmpty)

        await library.cacheWrite?.value
        let cached = Library(
            cacheURL: root.appending(path: "library.json"),
            defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        await cached.load(for: credentials)
        let relaunched = RecordingOrder(library: cached, store: store(root), server: server)
        #expect(relaunched.isFavourite(relaunched.target(of: b, in: work)))
        #expect(relaunched.isFavourite(album: "a"))
        #expect(relaunched.reference(of: work)?.id == b.id)
    }

    /// When the connection comes back, the queue goes to the server with the newest choice for each target.
    @Test func reconnectSendsTheNewestChoiceOfEachTargetOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let songs = [song("a", year: 2001), song("b", year: 1990)]
        let library = try await library(songs, root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let a = try #require(work.recordings.first { $0.album == "a" })
        let b = try #require(work.recordings.first { $0.album == "b" })
        let server = FavouriteFixture()
        await server.configure(Starred(), failure: FavouriteFixture.offline)
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.toggle(order.target(of: a, in: work))
        await order.toggle(order.target(of: b, in: work))
        await order.toggle(order.target(of: a, in: work))
        await order.toggle(.album("b"))
        await order.toggle(.album("b"))
        await order.toggle(.album("b"))
        #expect(try store(root).load().pendingFavourites.count == 3)
        #expect(order.serverTrouble == .unreachable)

        await server.configure(Starred(song: [songs[1]], album: [Album(id: "b", name: "b")]))
        await order.synchronize()
        #expect(order.serverTrouble == nil)
        #expect(await server.writes == [["b-1"], ["-a-1"], ["album:b"]])
        #expect(try store(root).load().pendingFavourites.isEmpty)
        #expect(!order.isFavourite(order.target(of: a, in: work)))
        #expect(order.isFavourite(order.target(of: b, in: work)))
        #expect(order.isFavourite(album: "b"))

        // After the sync, the server is right again: a star removed elsewhere goes.
        await server.configure(Starred())
        await order.refresh()
        #expect(!order.isFavourite(order.target(of: b, in: work)))
        #expect(!order.isFavourite(album: "b"))
        #expect(await server.writes.count == 3)
    }

    /// A star read while a change waits keeps the change, and the change goes first at the next refresh.
    @Test func aStarReadKeepsChangesThatWait() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let songs = [song("a", starred: true)]
        let library = try await library(songs, root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let a = try #require(work.recordings.first)
        let server = FavouriteFixture()
        await server.configure(Starred(song: songs), failure: FavouriteFixture.refusal, readsFail: false)
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.toggle(order.target(of: a, in: work))
        #expect(!order.isFavourite(order.target(of: a, in: work)))
        order.error = nil
        await order.refresh()
        #expect(!order.isFavourite(order.target(of: a, in: work)))
        #expect(order.error == nil)
        await server.configure(Starred())
        await order.refresh()
        #expect(await server.writes == [["-a-1"]])
        #expect(!order.isFavourite(order.target(of: a, in: work)))
    }

    @Test func deviceFilesWithoutAQueueStillLoad() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = store(root)
        try FileManager.default.createDirectory(
            at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"favouriteWorks":["w"]}"#.utf8).write(to: store.url)
        #expect(try store.load() == DeviceStore.Data(favouriteWorks: ["w"]))
    }

    /// The device file as release 0.30.0 writes it, with a queue. An update must show the same favourites, send the
    /// same stars, and write a file that the release still reads.
    private static let releasedFile = #"""
        {"favouriteWorks":["mbid:w"],"favouriteAlbums":["a"],
        "favouriteArtists":[{"id":"person-a","name":"Person a","sortName":"a, Person"}],
        "pendingFavourites":[
        {"id":"0E6F1C1B-5D0B-4C43-9A58-0F2B7C3C1A01","songs":["b-1","b-2"],"isSet":true},
        {"id":"0E6F1C1B-5D0B-4C43-9A58-0F2B7C3C1A02","songs":["c-1"],"isSet":false},
        {"id":"0E6F1C1B-5D0B-4C43-9A58-0F2B7C3C1A03","songs":[],"album":"a","isSet":true},
        {"id":"0E6F1C1B-5D0B-4C43-9A58-0F2B7C3C1A04","songs":[],
        "artist":{"id":"person-b","name":"Person b"},"isSet":false}],
        "notes":{},"workIDNotes":[],"exactRoleNotes":[],"recentSearches":[],"unplaced":[]}
        """#

    @Test func theFavouritesOfTheReleasedVersionLoadAndSaveUnchanged() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = store(root)
        try FileManager.default.createDirectory(
            at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let released = Data(Self.releasedFile.utf8)
        try released.write(to: store.url)
        let data = try store.load()
        #expect(data.favouriteWorks == ["mbid:w"])
        #expect(data.favouriteAlbums == ["a"])
        #expect(data.favouriteArtists == [.init(id: "person-a", name: "Person a", sortName: "a, Person")])
        #expect(
            data.pendingFavourites.map(\.target) == [
                .songs(["b-1", "b-2"]), .songs(["c-1"]), .album("a"), .artist(.init(id: "person-b", name: "Person b")),
            ])
        #expect(data.pendingFavourites.map(\.isSet) == [true, false, true, false])
        #expect(data.pendingFavourites.first?.id == UUID(uuidString: "0E6F1C1B-5D0B-4C43-9A58-0F2B7C3C1A01"))

        try store.save(data)
        let before = try #require(try JSONSerialization.jsonObject(with: released) as? NSDictionary)
        let after = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as? NSDictionary)
        #expect(after == before)
    }

    @Test func theQueueOfTheReleasedVersionShowsAndGoesToTheServer() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library(
            [song("a"), song("b"), song("b", track: 2), song("c", starred: true)], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let store = store(root)
        try FileManager.default.createDirectory(
            at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(Self.releasedFile.utf8).write(to: store.url)
        let server = FavouriteFixture()
        let order = RecordingOrder(library: library, store: store, server: server)
        #expect(order.rows(of: work).filter(\.isFavourite).map(\.recording.album) == ["b"])
        #expect(order.isFavourite(.album("a")))
        #expect(order.isFavourite(.work("mbid:w")))
        #expect(order.isFavourite(person: "Person a"))
        #expect(!order.isFavourite(person: "Person b"))
        #expect(
            order.pendingChanges.map { order.title(of: $0) }
                == ["Movement 1, Movement 2", "Movement 1", "a", "Person b"])
        await order.synchronize()
        #expect(await server.writes == [["b-1", "b-2"], ["-c-1"], ["album:a"], ["-artist:person-b"]])
        #expect(try store.load().pendingFavourites.isEmpty)
    }

    /// A newer choice replaces only what it covers. The other songs of an older choice still wait.
    @Test func aNewerChoiceReplacesOnlyItsOwnTarget() throws {
        let artist = Song.Artist(id: "p", name: "Old name")
        let renamed = Song.Artist(id: "p", name: "New name")
        var data = DeviceStore.Data()
        for target: FavouriteTarget in [.songs(["1", "2"]), .album("1"), .artist(artist), .songs(["2"])] {
            data.queue(try #require(DeviceStore.FavouriteChange(target: target, isSet: true)))
        }
        #expect(data.pendingFavourites.map(\.target) == [.songs(["1"]), .album("1"), .artist(artist), .songs(["2"])])
        for target: FavouriteTarget in [.artist(renamed), .album("1"), .songs(["1", "2"])] {
            data.queue(try #require(DeviceStore.FavouriteChange(target: target, isSet: false)))
        }
        #expect(data.pendingFavourites.map(\.target) == [.artist(renamed), .album("1"), .songs(["1", "2"])])
        #expect(data.pendingFavourites.allSatisfy { !$0.isSet })
    }

    /// The server knows no works, and a star needs an ID.
    @Test func aTargetWithoutAServerIDNeverWaits() {
        #expect(DeviceStore.FavouriteChange(target: .work("w"), isSet: true) == nil)
        #expect(DeviceStore.FavouriteChange(target: .songs([]), isSet: true) == nil)
    }

    /// An album favourite does not star the tracks (ADR 0013), also when the server gave the album no ID.
    @Test func anAlbumMenuStarsTheAlbumOrNothing() throws {
        let withID = try #require(WorkIndex.albums(of: [song("a"), song("a", track: 2)]).first)
        #expect(ItemMenu.album(withID).favourite == .album("a"))
        var bare = song("b")
        bare.albumId = nil
        let withoutID = try #require(WorkIndex.albums(of: [bare]).first)
        #expect(ItemMenu.album(withoutID).favourite == nil)
    }

    /// An older build stored a manual order of recordings. The app does not read it and removes it from the file.
    @Test func theStoredOrderOfAnOlderBuildIsRemovedAndNotRead() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let songs = [song("a", year: 2001, starred: true), song("b", year: 1990, starred: true)]
        let library = try await library(songs, root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let b = try #require(work.recordings.first { $0.album == "b" })
        let store = store(root)
        try FileManager.default.createDirectory(
            at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = #"{"favouriteWorks":["w"],"recordingOrder":{"\#(work.id)":["\#(b.id)"]}}"#
        try Data(old.utf8).write(to: store.url)
        let order = RecordingOrder(library: library, store: store)
        #expect(order.rows(of: work).map(\.recording.album) == ["a", "b"])
        let text = try String(contentsOf: store.url, encoding: .utf8)
        #expect(!text.contains("recordingOrder"))
        #expect(text.contains("favouriteWorks"))
        #expect(try store.load() == DeviceStore.Data(favouriteWorks: ["w"]))
    }

    /// A work favourite made while the server call runs stays, on the device too.
    @Test func changesDuringAFavouriteCallAreKept() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library(
            [song("a", year: 2001, starred: true), song("b", year: 1990), song("c", year: 1980)], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        _ = try #require(work.recordings.first { $0.album == "a" })
        let b = try #require(work.recordings.first { $0.album == "b" })
        let c = try #require(work.recordings.first { $0.album == "c" })
        let server = FavouriteFixture()
        let order = RecordingOrder(library: library, store: store(root), server: server)

        let confirm = try #require(order.begin(order.target(of: b, in: work)))
        await order.toggle(.work(work.id))
        await confirm()
        #expect(order.isFavourite(work))
        #expect(order.rows(of: work).map(\.recording.album) == ["a", "b", "c"])
        #expect(try store(root).load().favouriteWorks == [work.id])

        await server.configure(Starred(), failure: FavouriteFixture.refusal)
        let refused = try #require(order.begin(order.target(of: c, in: work)))
        await order.toggle(.work(work.id))
        await refused()
        #expect(!order.isFavourite(work))
        #expect(order.isFavourite(order.target(of: c, in: work)))
        #expect(order.rows(of: work).map(\.recording.album) == ["a", "b", "c"])
        #expect(try store(root).load().favouriteWorks.isEmpty)
    }

    /// An album favourite is a star on the album, not on its tracks, and it raises its recordings (ADR 0013).
    @Test func anAlbumFavouriteStarsTheAlbumAtOnceAndRaisesItsRecordings() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a", year: 2001), song("b", year: 1990)], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let server = FavouriteFixture()
        let order = RecordingOrder(library: library, store: store(root), server: server)
        let confirm = try #require(order.begin(.album("b")))
        #expect(order.isFavourite(album: "b"))
        #expect(order.rows(of: work).first?.reason == "Favourite album: b")
        await confirm()
        #expect(await server.writes == [["album:b"]])
        #expect(order.rows(of: work).allSatisfy { !$0.isFavourite })
        await order.toggle(.album("b"))
        #expect(!order.isFavourite(album: "b"))
        #expect(await server.writes == [["album:b"], ["-album:b"]])
    }

    @Test func aFailedAlbumFavouriteStays() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a")], root: root)
        let server = FavouriteFixture()
        await server.configure(Starred(), failure: FavouriteFixture.offline)
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.toggle(.album("a"))
        #expect(order.isFavourite(album: "a"))
        #expect(order.serverTrouble == .unreachable)
        await server.configure(Starred(), failure: FavouriteFixture.refusal)
        await order.toggle(.album("a"))
        #expect(!order.isFavourite(album: "a"))
        #expect(order.serverTrouble == .refused)
        #expect(order.error == nil)
        #expect(try store(root).load().pendingFavourites.map(\.isSet) == [false])
    }

    @Test func theFavouriteActionOfAFavouriteSaysUnfavourite() {
        #expect(FavouriteAction.title(isSet: true) == "Unfavourite")
        #expect(FavouriteAction.title(isSet: false) == "Favourite")
    }

    @Test func workFavouriteIsLocalAndSurvivesSignOut() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a")], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let server = FavouriteFixture()
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.toggle(.work(work.id))
        #expect(order.favouriteCount == 1)
        #expect(order.favouriteWorks.map(\.id) == [work.id])
        library.clear()
        let reconnected = RecordingOrder(library: library, store: store(root), server: server)
        #expect(reconnected.isFavourite(work))
        #expect(await server.writes.isEmpty)
        await reconnected.toggle(.work(work.id))
        #expect(!reconnected.isFavourite(work))
    }

    @Test func refreshDropsExternalUnstars() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let songs = [song("a", year: 2000, starred: true), song("b", year: 2020, starred: true)]
        let library = try await library(songs, root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let server = FavouriteFixture()
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await server.configure(Starred(song: [songs[1]]))
        await order.refresh()
        #expect(order.rows(of: work).filter(\.isFavourite).map(\.recording.album) == ["b"])
        await server.configure(Starred(song: songs))
        await order.refresh()
        #expect(order.rows(of: work).map(\.recording.album) == ["b", "a"])
    }

    @Test func missingYearsAndEqualYearsHaveStableOrderAndNoFavourite() {
        let work = WorkIndex.Work(
            id: "work", title: "Work", composer: "C", isTagged: true,
            recordings: [
                .init(id: "b", album: "B", year: 2000, songs: []),
                .init(id: "a", album: "A", year: 2000, songs: []),
                .init(id: "unknown", album: "U", songs: []),
            ])
        let order = RecordingOrder(library: Library())
        #expect(order.rows(of: work).map(\.id) == ["a", "b", "unknown"])
        #expect(order.rows(of: work).allSatisfy { !$0.isFavourite })
        #expect(order.reference(of: work)?.id == "a")
    }

    @Test func composerAndTechnicalStarsDoNotRaiseARecording() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var older = song("old", year: 1900)
        let composer = Song.Contributor(role: "composer", artist: .init(id: "composer", name: "Composer"))
        older.contributors = [
            composer,
            .init(role: "producer", artist: .init(id: "producer", name: "Producer")),
        ]
        var newer = song("new", year: 2020)
        newer.contributors?.append(composer)
        let library = try await library([older, newer], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let server = FavouriteFixture()
        await server.configure(
            Starred(artist: [.init(id: "composer", name: "Composer"), .init(id: "producer", name: "Producer")]))
        let order = RecordingOrder(library: library, server: server)
        await order.refresh()
        #expect(order.reference(of: work)?.album == "new")
        #expect(order.rows(of: work).allSatisfy { $0.reason == nil })
    }

    @Test func aStarredArtistMarksAPersonAsAFavourite() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a")], root: root)
        let server = FavouriteFixture()
        await server.configure(Starred(artist: [.init(id: "person-a", name: "Person a")]))
        let order = RecordingOrder(library: library, server: server)
        #expect(!order.isFavourite(person: "Person a"))
        await order.refresh()
        #expect(order.isFavourite(person: "Person a"))
        #expect(!order.isFavourite(person: "Person b"))
    }

    @Test func aPersonRowOffersOnlyTheFavourite() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a")], root: root)
        let server = FavouriteFixture()
        let order = RecordingOrder(library: library, store: store(root), server: server)
        let row = PersonActions(name: "Person a", order: order)
        #expect(row.actions == [.favourite])
        #expect(!row.isSet)
        #expect(row.title(of: .favourite) == "Favourite")
        row.run(.favourite)
        #expect(order.isFavourite(person: "Person a"))
        #expect(row.isSet)
        #expect(row.title(of: .favourite) == "Unfavourite")
        row.run(.favourite)
        #expect(!order.isFavourite(person: "Person a"))
        #expect(!row.isSet)
        #expect(PersonActions(name: "No server ID", order: order).actions.isEmpty)
    }

    @Test func artistChoicesStayOfflineThenRefreshFromTheServer() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var track = song("a")
        let composer = Song.Artist(id: "composer", name: "Composer")
        track.displayComposer = composer.name
        track.contributors?.append(.init(role: "composer", artist: composer))
        let library = try await library([track, song("b", year: 2020)], root: root)
        let server = FavouriteFixture()
        await server.configure(Starred(), failure: FavouriteFixture.offline)
        let order = RecordingOrder(library: library, store: store(root), server: server)
        let composerTarget = try #require(order.target(person: "Composer"))
        let sendComposer = try #require(order.begin(composerTarget))
        #expect(order.isFavourite(person: "Composer"))
        #expect(order.favouriteComposers.map(\.name) == ["Composer"])
        await sendComposer()
        let performerTarget = try #require(order.target(person: "Person a"))
        let sendPerformer = try #require(order.begin(performerTarget))
        #expect(order.isFavourite(person: "Person a"))
        await sendPerformer()
        #expect(order.error == nil)
        #expect(order.pendingChanges.count == 2)
        #expect(order.title(of: order.pendingChanges[0]) == "Composer")
        let restored = RecordingOrder(library: library, store: store(root), server: server)
        #expect(restored.isFavourite(person: "Composer"))
        #expect(restored.isFavourite(person: "Person a"))
        #expect(restored.favouritePerformers.map(\.name) == ["Person a"])
        await server.configure(Starred(artist: [composer, .init(id: "person-a", name: "Person a")]))
        await restored.refresh()
        #expect(await server.writes == [["artist:composer"], ["artist:person-a"]])
        #expect(restored.pendingChanges.isEmpty)
        #expect(library.songs.allSatisfy { $0.starred == nil })
        await server.configure(Starred())
        await restored.refresh()
        #expect(!restored.isFavourite(person: "Composer"))
        #expect(!restored.isFavourite(person: "Person a"))
        #expect(order.target(person: "No server ID") == nil)
    }

    @Test func mixedOfflineTargetsKeepOnlyTheNewestChoiceAndTheirOrder() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a")], root: root)
        let server = FavouriteFixture()
        await server.configure(Starred(), failure: FavouriteFixture.offline, readsFail: false)
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.toggle(try #require(order.target(person: "Person a")))
        await order.toggle(.album("a"))
        let work = try #require(library.index.composers.first?.works.first)
        let recording = try #require(work.recordings.first)
        await order.toggle(order.target(of: recording, in: work))
        await order.toggle(try #require(order.target(person: "Person a")))
        await order.refresh()
        #expect(order.pendingChanges.count == 3)
        #expect(order.pendingChanges[0].target == .album("a"))
        #expect(order.pendingChanges[1].target == .songs(["a-1"]))
        #expect(order.pendingChanges[2].target == .artist(.init(id: "person-a", name: "Person a")))
        #expect(order.pendingChanges[2].isSet == false)
        #expect(order.isFavourite(album: "a"))
        #expect(!order.isFavourite(person: "Person a"))
        #expect(order.favouriteAlbums.map(\.title) == ["a"])
        #expect(order.favouriteCount == 2)
        await server.configure(Starred())
        await order.synchronize()
        #expect(await server.writes == [["album:a"], ["a-1"], ["-artist:person-a"]])
        #expect(order.pendingChanges.isEmpty)
    }

    @Test func aStarredUncreditedRecordingStaysAFavouriteThroughItsAlbum() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var uncredited = song("a", starred: true, track: 2)
        uncredited.displayComposer = nil
        let library = try await library([song("a"), uncredited], root: root)
        let order = RecordingOrder(library: library, store: store(root), server: FavouriteFixture())
        #expect(order.favouriteRecordings.isEmpty)
        #expect(order.favouriteUncreditedParts.map(\.album.title) == ["a"])
        #expect(order.favouriteUncreditedParts.flatMap(\.recordings).flatMap(\.songs).map(\.id) == ["a-2"])
        #expect(order.favouriteCount == 1)
        // The star on the album already lists it.
        await order.toggle(.album("a"))
        #expect(order.favouriteUncreditedParts.isEmpty)
        #expect(order.favouriteCount == 1)
    }

    @Test func aFavouriteRecordingFollowsALocalPlay() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a", starred: true)], root: root)
        let order = RecordingOrder(library: library, store: store(root), server: FavouriteFixture())
        #expect(order.favourites.recordings.first?.recording.isHeard == false)
        var played = try #require(library.songs.first)
        played.playCount = 1
        played.played = "2027-01-02T12:00:00Z"
        library.projectedPlays = { _ in [played] }
        library.localPlay(played.id)
        #expect(order.favourites.recordings.first?.recording.isHeard == true)
    }

    /// Library reads its favourites on each draw. Reads without a change share one build, and each kind of change
    /// makes a new one.
    @Test func libraryFavouritesAreBuiltOnceForEachChange() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var uncredited = song("d", starred: true)
        uncredited.displayComposer = nil
        let library = try await library([song("a", starred: true), song("b"), uncredited], root: root)
        let order = RecordingOrder(library: library, store: store(root), server: FavouriteFixture())
        func storage(_ favourites: LibraryPage.Favourites) -> UnsafePointer<RecordingOrder.Favourite>? {
            favourites.recordings.withUnsafeBufferPointer { $0.baseAddress }
        }
        // The first value stays alive during the second read, so a second build cannot take its address.
        func readsShareOneBuild() -> Bool {
            let first = order.favourites
            return withExtendedLifetime(first) { storage(first) == storage(order.favourites) }
        }
        let work = try #require(library.index.composers.first?.works.first)
        let b = try #require(work.recordings.first { $0.album == "b" })
        #expect(order.favourites.recordings.map(\.recording.album) == ["a"])
        #expect(order.favourites.uncredited.map(\.album.title) == ["d"])
        #expect(storage(order.favourites) != nil)
        #expect(readsShareOneBuild())

        await order.toggle(order.target(of: b, in: work))
        #expect(order.favourites.recordings.map(\.recording.album) == ["a", "b"])
        await order.toggle(.work(work.id))
        #expect(order.favourites.works.map(\.id) == [work.id])
        await order.toggle(.album("d"))
        #expect(order.favourites.albums.map(\.title) == ["d"])
        #expect(order.favourites.uncredited.isEmpty)
        await order.toggle(try #require(order.target(person: "Person a")))
        #expect(order.favourites.performers.map(\.name) == ["Person a"])
        #expect(readsShareOneBuild())
        library.clear()
        #expect(order.favourites.recordings.isEmpty)
        #expect(order.favourites.works.isEmpty)
        #expect(order.favourites.performers.isEmpty)
    }

    @Test func newestIsReferenceWithoutFavourites() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("old", year: 1900), song("new", year: 2020)], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let order = RecordingOrder(library: library, store: store(root))
        #expect(order.reference(of: work)?.album == "new")
    }

    @Test func corruptDeviceDataReportsAnErrorAndRemainsOnDisk() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = store(root)
        try FileManager.default.createDirectory(
            at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data("invalid".utf8)
        try bytes.write(to: store.url)
        let library = try await library([song("a")], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let recording = try #require(work.recordings.first)
        let server = FavouriteFixture()
        let order = RecordingOrder(library: library, store: store, server: server)
        #expect(order.loadError != nil)
        #expect(order.error == nil)
        await order.refresh()
        #expect(order.error == nil)
        await order.toggle(.work(work.id))
        #expect(!order.isFavourite(work))
        #expect(order.error == order.loadError)
        await order.toggle(order.target(of: recording, in: work))
        #expect(await server.writes.isEmpty)
        #expect(try Data(contentsOf: store.url) == bytes)
    }

    @Test(arguments: [FavouriteFixture.offline as any Error, FavouriteFixture.refusal])
    func refreshFailureDoesNotReportASaveFailure(_ failure: any Error) async {
        let server = FavouriteFixture()
        await server.configure(Starred(), failure: failure)
        let order = RecordingOrder(library: Library(), server: server)
        await order.refresh()
        #expect(order.error == nil)
        #expect(order.refreshError == failure.localizedDescription)
        await server.configure(Starred())
        await order.refresh()
        #expect(order.refreshError == nil)
    }

    /// Only a read of the stars shows a change that another device made while this one was offline.
    @Test func reconnectReadsTheStarsAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a")], root: root)
        let server = SilentServer()
        await server.open()
        let order = RecordingOrder(library: library, store: store(root), server: server)
        var listened = false
        await AppModel.synchronizeAfterReconnect(order: order, listening: { listened = true })
        #expect(await server.calls == 1)
        #expect(listened)
    }

    /// The path can report a connection before the server answers, so the first send after a reconnect can fail.
    /// The app tries again, and the waiting choice clears with no step of the listener.
    @Test func reconnectTriesAgainUntilTheServerAnswers() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a")], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let a = try #require(work.recordings.first)
        let server = FavouriteFixture()
        await server.configure(Starred(), failure: FavouriteFixture.offline)
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.toggle(order.target(of: a, in: work))
        #expect(order.pendingChanges.count == 1)

        await server.configure(Starred(song: [song("a")]))
        await server.dropStars(2)
        await AppModel.synchronizeAfterReconnect(
            order: order, listening: {}, retries: [.milliseconds(10), .milliseconds(10), .milliseconds(10)])
        #expect(order.pendingChanges.isEmpty)
        #expect(order.serverTrouble == nil)
        #expect(await server.writes == [["a-1"]])
        #expect(order.isFavourite(order.target(of: a, in: work)))
    }

    /// Offline, one favourite changes twice, and Diagnostics lists only the newest choice. A pull to
    /// refresh in Diagnostics checks the server and also sends that choice.
    @Test func diagnosticsRefreshChecksTheServerAndSendsTheNewestChoice() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a")], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let a = try #require(work.recordings.first)
        let server = FavouriteFixture()
        await server.configure(Starred(), failure: FavouriteFixture.offline)
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.toggle(order.target(of: a, in: work))
        await order.toggle(order.target(of: a, in: work))
        #expect(order.pendingChanges.count == 1)
        #expect(order.pendingChanges.first?.isSet == false)

        await server.configure(Starred())
        var checked = false
        var listened = false
        let ended = await AppModel.refreshServer(
            check: { checked = true }, order: order, listening: { listened = true })
        #expect(ended)
        #expect(checked)
        #expect(listened)
        #expect(order.pendingChanges.isEmpty)
        #expect(order.serverTrouble == nil)
        #expect(await server.writes == [["-a-1"]])
        #expect(!order.isFavourite(order.target(of: a, in: work)))
    }

    /// A server that does not answer never keeps the pull spinning. The calls go on and finish later.
    @Test(.timeLimit(.minutes(1)))
    func diagnosticsRefreshEndsWhenTheServerIsSilent() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a")], root: root)
        let server = SilentServer()
        let order = RecordingOrder(library: library, store: store(root), server: server)
        _ = order.begin(.album("a"))
        #expect(order.pendingChanges.count == 1)

        let started = ContinuousClock.now
        let ended = await AppModel.refreshServer(
            check: { _ = await server.getStarred() }, order: order, listening: {}, limit: .milliseconds(200))
        #expect(!ended)
        #expect(ContinuousClock.now - started < .seconds(10))
        #expect(order.pendingChanges.count == 1)

        await server.open()
        await order.synchronize()
        #expect(order.pendingChanges.isEmpty)
    }

    /// Each favourite control changes its state in the tap itself, while the server has not answered. A star does
    /// not rebuild the index, because the rebuild holds the main actor under the tap (ADR 0052).
    @Test func aTapChangesStateWithNoServerAnswerAndKeepsTheIndex() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a", year: 2001), song("b", year: 1990)], root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let b = try #require(work.recordings.first { $0.album == "b" })
        let server = SilentServer()
        let order = RecordingOrder(library: library, store: store(root), server: server)
        let change = IndexChange()
        withObservationTracking {
            _ = library.index
        } onChange: {
            MainActor.assumeIsolated { change.seen = true }
        }

        order.toggleAtOnce(order.target(of: b, in: work))
        #expect(order.isFavourite(order.target(of: b, in: work)))
        #expect(order.rows(of: work).map(\.recording.album) == ["b", "a"])
        #expect(order.favouriteRecordings.map(\.recording.album) == ["b"])
        order.toggleAtOnce(.album("a"))
        #expect(order.isFavourite(album: "a"))
        order.toggleAtOnce(.work(work.id))
        #expect(order.isFavourite(work))
        #expect(!change.seen)
        #expect(order.serverTrouble == nil)
        #expect(order.error == nil)

        await server.open()
        await order.synchronize()
        #expect(try store(root).load().pendingFavourites.isEmpty)
        #expect(order.isFavourite(order.target(of: b, in: work)))
        #expect(order.isFavourite(album: "a"))
        await library.cacheWrite?.value
        let cached = try LibraryCache.read(from: root.appending(path: "library.json"))
        #expect(cached.songs.first { $0.id == "b-1" }?.starred != nil)
    }

    @Test func troublesJoinIntoOneStatus() {
        #expect(ServerTrouble(URLError(.timedOut)) == .unreachable)
        #expect(ServerTrouble(FavouriteFixture.refusal) == .refused)
        #expect(ServerTrouble.worst([nil, .refused]) == .refused)
        #expect(ServerTrouble.worst([.refused, .unreachable]) == .unreachable)
        #expect(ServerTrouble.worst([nil, nil]) == nil)
    }

    @Test func unchangedStarsDoNotRebuildOrWriteTheLibrary() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a", starred: true)], root: root)
        let change = IndexChange()
        withObservationTracking {
            _ = library.index
        } onChange: {
            MainActor.assumeIsolated { change.seen = true }
        }
        library.replaceStars(["a-1"])
        #expect(!change.seen)
        #expect(library.cacheWrite == nil)
    }

    @Test func starCacheWritesKeepTheirOrderAndClearRunsLast() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([song("a")], root: root)
        library.setStarred(["a-1"], true)
        library.setStarred(["a-1"], false)
        library.setStarred(["a-1"], true)
        await library.cacheWrite?.value
        let cache = root.appending(path: "library.json")
        #expect(try LibraryCache.read(from: cache).songs.first?.starred != nil)
        library.setStarred(["a-1"], false)
        library.clear()
        await library.cacheWrite?.value
        #expect(!FileManager.default.fileExists(atPath: cache.path))
    }

    @Test func aRefusalSurvivesARelaunchAndGoesAtTheNextLaunch() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let songs = [song("a")]
        let library = try await library(songs, root: root)
        let work = try #require(library.index.composers.first?.works.first)
        let recording = try #require(work.recordings.first)
        let server = FavouriteFixture()
        await server.configure(Starred(), failure: FavouriteFixture.refusal)
        let order = RecordingOrder(library: library, store: store(root), server: server)
        await order.toggle(order.target(of: recording, in: work))
        #expect(order.serverTrouble == .refused)
        #expect(order.error == nil)
        #expect(order.isFavourite(order.target(of: recording, in: work)))
        await server.configure(Starred(song: songs))
        let relaunched = RecordingOrder(library: library, store: store(root), server: server)
        await relaunched.refresh()
        #expect(relaunched.error == nil)
        #expect(await server.writes == [["a-1"]])
        #expect(relaunched.isFavourite(relaunched.target(of: recording, in: work)))
        #expect(try store(root).load().pendingFavourites.isEmpty)
    }
}
