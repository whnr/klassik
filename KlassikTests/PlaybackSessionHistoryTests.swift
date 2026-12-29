import Foundation
import Testing

@testable import Klassik

@Suite(.serialized)
@MainActor
struct PlaybackSessionHistoryTests {
    private func makeSession(_ server: InMemoryServer, defaults: UserDefaults) -> (PlaybackSession, FakeEngine) {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "downloads"),
            defaults: defaults)
        let engine = FakeEngine()
        let session = PlaybackSession(engine: engine, store: store, defaults: defaults)
        session.server = server
        return (session, engine)
    }

    private func item(_ id: String, album: Bool = false) -> QueueItem {
        let songs = (0..<2).map {
            Song(id: "\(id)-\($0)", title: "Movement \($0)", duration: 10, displayComposer: "Fixture")
        }
        let recording = WorkIndex.Recording(id: id, album: id, songs: songs, isAlbum: album)
        let work = WorkIndex.Work(id: id, title: id, composer: "Fixture", isTagged: false, recordings: [recording])
        return QueueItem(work: work, recording: recording)
    }

    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: UUID().uuidString))
    }

    @Test func relaunchRestoresPausedAndResumeLoadsTheSavedPlace() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let (session, engine) = makeSession(server, defaults: defaults)
        let first = item("first")
        let album = item("album", album: true)
        session.play(queue: [first, album], from: 1)
        engine.playing = (1, 3.25)
        session.pause()
        await session.saveQueue()
        let (relaunch, freshEngine) = makeSession(server, defaults: defaults)
        await relaunch.restoreQueue()
        #expect(relaunch.item?.id == first.id)
        #expect(relaunch.upNext.map(\.id) == [album.id])
        #expect(relaunch.upNext.first?.recording.isAlbum == true)
        #expect(relaunch.movement == 1)
        #expect(relaunch.position == 3.25)
        #expect(relaunch.isPaused)
        #expect(freshEngine.loads.isEmpty)
        relaunch.resume()
        #expect(
            freshEngine.loads.last
                == FakeEngine.Load(songs: ["first-0", "first-1", "album-0", "album-1"], movement: 1, offset: 3.25))
        session.stop()
        relaunch.stop()
    }

    @Test(arguments: [(["b", "a"], true), (["b"], true), (["b", "a"], false)])
    func restoredPlayerUsesQueueMovements(ids: [String], classical: Bool) async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let songs = ["a", "b"].enumerated().map { index, id in
            Song(
                id: id, title: id, album: "Album", track: index + 1, duration: 600,
                genres: [.init(name: classical ? "Classical" : "Pop")], displayComposer: "Fixture",
                works: [.init(name: "Work")])
        }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = root.appending(path: "library.json")
        let credentials = ServerCredentials(
            url: URL(string: "https://music.example.org")!, username: "fixture", password: "fixture")
        try LibraryCache(server: credentials.url, username: credentials.username, syncedAt: .now, songs: songs).write(
            to: cache)
        let library = Library(cacheURL: cache, defaults: defaults)
        await library.load(for: credentials)
        let queued = ids.compactMap { id in songs.first { $0.id == id } }
        await server.setQueue(ServerPlayQueue(current: ids[0], position: 1000, entry: queued))
        let (session, engine) = makeSession(server, defaults: defaults)
        await session.restoreQueue()
        let item = try #require(session.item)
        #expect(Page(playing: item) == .recording(work: item.work.id, recording: item.recording.id))
        let original = library.recording(work: item.work.id, recording: item.recording.id)
        #expect(original?.recording.songs.map(\.id) == (classical ? ["a", "b"] : nil))
        let page = try #require(library.recording(work: item.work.id, recording: item.recording.id, playing: item))
        #expect(page.recording.songs.map(\.id) == ids)
        for index in ids.indices {
            session.play(QueueItem(work: page.work, recording: page.recording), from: index)
            #expect(engine.loads.last?.songs[index] == ids[index])
            #expect(engine.loads.last?.movement == index)
        }
        session.stop()
    }

    @Test func favouriteStateFollowsTheLibraryWhileThePageShowsAQueueCopy() async throws {
        // The work has a second recording, so a page that keeps the queue's work copy lists too few recordings.
        let songs = [("a", "Album"), ("b", "Album"), ("c", "Other Album"), ("d", "Other Album")].enumerated().map {
            index, entry in
            Song(
                id: entry.0, title: entry.0, album: entry.1, track: index % 2 + 1, duration: 600,
                genres: [.init(name: "Classical")], displayComposer: "Fixture", works: [.init(name: "Work")])
        }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let credentials = ServerCredentials(
            url: URL(string: "https://music.example.org")!, username: "fixture", password: "fixture")
        let cache = root.appending(path: "library.json")
        try LibraryCache(server: credentials.url, username: credentials.username, syncedAt: .now, songs: songs).write(
            to: cache)
        let library = Library(cacheURL: cache, defaults: try defaults())
        await library.load(for: credentials)
        let work = try #require(library.index.composers.first?.works.first)
        #expect(work.recordings.count == 2)
        // The queue holds one movement of one recording, as a partial restore does.
        var copy = try #require(work.recordings.first { $0.songs.first?.id == "a" })
        copy.songs = [copy.songs[1]]
        var queued = work
        queued.recordings = [copy]
        let current = library.current(work: queued, recording: copy)
        #expect(current.recording.songs.map(\.id) == ["a", "b"])
        #expect(Set(current.work.recordings.flatMap(\.songs).map(\.id)) == ["a", "b", "c", "d"])
        #expect(!library.isFavourite(library.current(work: work, recording: copy).recording))
        library.setStarred(["a", "b"], true)
        #expect(library.isFavourite(library.current(work: work, recording: copy).recording))
        library.setStarred(["a", "b"], false)
        #expect(!library.isFavourite(library.current(work: work, recording: copy).recording))
    }

    @Test(.timeLimit(.minutes(1)))
    func pendingQueueRestoresWhilePendingPlaysWait() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let history = PlaybackHistory(server: server, defaults: defaults)
        let first = item("first")
        await server.setFailure(true)
        for _ in 0..<100 {
            history.hear(item: first, movement: 0, position: 5, duration: 10, enabled: true)
            history.endListening()
        }
        history.save(items: [first], movement: 1, position: 3)
        await history.flush()
        await server.setFailure(false)
        await server.suspendScrobble()
        let (session, _) = makeSession(server, defaults: defaults)
        while !(await server.isScrobbling) { await Task.yield() }
        await session.restoreQueue()
        #expect(session.item?.id == first.id)
        #expect(session.position == 3)
        #expect(session.isPaused)
        #expect(await server.scrobbles.isEmpty)
        await server.releaseScrobble()
        await session.synchronizeListeningData()
        #expect(await server.scrobbles.count == 100)
        #expect(await server.queue?.current == "first-1")
    }

    @Test func anUntouchedLaunchDoesNotClearTheServerQueue() async throws {
        let server = InMemoryServer()
        let (session, _) = makeSession(server, defaults: try defaults())
        await session.saveQueue()
        #expect(await server.savedQueues.isEmpty)
    }

    @Test func slowRestoreCannotReplaceNewPlayback() async throws {
        let server = InMemoryServer()
        let (session, _) = makeSession(server, defaults: try defaults())
        await server.suspendRestore()
        let restoring = Task { await session.restoreQueue() }
        while !(await server.isRestoring) { await Task.yield() }
        let chosen = item("chosen")
        session.play(chosen)
        await server.releaseRestore(
            ServerPlayQueue(current: "old", position: 1000, entry: [Song(id: "old", title: "Old", duration: 10)]))
        await restoring.value
        #expect(session.item?.id == chosen.id)
        #expect(!session.isPaused)
        session.stop()
    }

    @Test func switchingAccountsDiscardsASlowRestore() async throws {
        let server = InMemoryServer()
        let (session, _) = makeSession(server, defaults: try defaults())
        await server.suspendRestore()
        let restoring = Task { await session.restoreQueue() }
        while !(await server.isRestoring) { await Task.yield() }
        let other = InMemoryServer()
        session.server = other
        await server.releaseRestore(
            ServerPlayQueue(current: "old", position: 1000, entry: [Song(id: "old", title: "Old", duration: 10)]))
        await restoring.value
        #expect(session.item == nil)
        #expect(await other.savedQueues.isEmpty)
    }

    @Test func accountChangeKeepsTheOldQueueOnItsOwnServer() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let (session, engine) = makeSession(server, defaults: defaults)
        session.play(item("first"))
        engine.playing = (0, 3)
        await session.saveQueue()
        let other = InMemoryServer()
        session.server = other
        #expect(session.item == nil)
        await session.saveQueue()
        #expect(await other.savedQueues.isEmpty)
        let (relaunch, _) = makeSession(server, defaults: defaults)
        await relaunch.restoreQueue()
        #expect(relaunch.item?.recording.id == "first")
        #expect(relaunch.position == 3)
    }

    @Test func naturalEndsScrobbleEachMovementAndClearTheQueue() async throws {
        let server = InMemoryServer()
        let (session, engine) = makeSession(server, defaults: try defaults())
        session.play(item("first"))
        engine.end(0)
        engine.end(1)
        await session.saveQueue()
        #expect(await server.scrobbles == ["first-0", "first-1"])
        #expect(await server.queue?.entry?.isEmpty == true)
        #expect(session.queueEnded)
    }

    @Test func offlinePlaybackSendsOnReconnectWithoutMorePlayback() async throws {
        let server = InMemoryServer()
        let (session, engine) = makeSession(server, defaults: try defaults())
        await server.setFailure(true)
        session.play(item("first"))
        engine.end(0)
        engine.end(1)
        await session.saveQueue()
        #expect(await server.scrobbles.isEmpty)
        #expect(session.queueEnded)
        await server.setFailure(false)
        await session.synchronizeListeningData()
        #expect(await server.scrobbles == ["first-0", "first-1"])
    }

    @Test func loginRetriesOfflinePlaysAfterSignOut() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let (session, engine) = makeSession(server, defaults: defaults)
        await server.setFailure(true)
        session.play(item("first"))
        engine.end(0)
        engine.end(1)
        await session.saveQueue()
        session.server = nil
        await server.setFailure(false)
        let (relaunched, _) = makeSession(server, defaults: defaults)
        await relaunched.saveQueue()
        #expect(await server.scrobbles == ["first-0", "first-1"])
    }

    @Test func loginSharesAnInFlightScrobbleAndRetainsNewPlays() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let (session, engine) = makeSession(server, defaults: defaults)
        await server.suspendScrobble()
        session.play(item("first"))
        engine.end(0)
        while !(await server.isScrobbling) { await Task.yield() }
        session.server = nil
        let reconnected = InMemoryServer(listeningDataKey: server.listeningDataKey)
        session.server = reconnected
        session.play(item("second"))
        engine.end(0)
        session.pause()
        await server.releaseScrobble()
        await session.synchronizeListeningData()
        #expect(await server.scrobbleAttempts == ["first-0"])
        #expect(await server.scrobbles == ["first-0"])
        #expect(await reconnected.scrobbleAttempts == ["second-0"])
        #expect(await reconnected.scrobbles == ["second-0"])
        let (relaunched, _) = makeSession(reconnected, defaults: defaults)
        await relaunched.synchronizeListeningData()
        #expect(await reconnected.scrobbles == ["second-0"])
        session.stop()
    }

    @Test func pauseSeekAndResumeDoNotDuplicateOrInventAPlay() async throws {
        let server = InMemoryServer()
        let (session, engine) = makeSession(server, defaults: try defaults())
        session.play(item("first"))
        engine.playing = (0, 4)
        session.pause()
        await session.saveQueue()
        #expect(await server.scrobbles.isEmpty)
        session.seek(to: 8)
        session.resume()
        engine.playing = (0, 9)
        session.pause()
        await session.saveQueue()
        #expect(await server.scrobbles == ["first-0"])
        session.resume()
        engine.end(0)
        await session.saveQueue()
        #expect(await server.scrobbles == ["first-0"])
        session.stop()
    }

    @Test func disabledScrobblesPersistAndPlaybackStillSaves() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let (session, engine) = makeSession(server, defaults: defaults)
        session.scrobblesEnabled = false
        session.play(item("first"))
        engine.end(0)
        engine.playing = (1, 6)
        session.pause()
        await session.saveQueue()
        #expect(await server.scrobbles.isEmpty)
        #expect(await server.queue?.position == 6000)
        let (relaunch, _) = makeSession(server, defaults: defaults)
        #expect(!relaunch.scrobblesEnabled)
        await relaunch.restoreQueue()
        #expect(relaunch.position == 6)
        session.stop()
    }

    @Test func restoredTimeDoesNotCountAsPlayback() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let (session, _) = makeSession(server, defaults: defaults)
        session.scrobblesEnabled = false
        session.play(item("first"), from: 1, at: 8)
        session.pause()
        await session.saveQueue()
        let (relaunch, engine) = makeSession(server, defaults: defaults)
        await relaunch.restoreQueue()
        relaunch.scrobblesEnabled = true
        relaunch.resume()
        engine.end(1)
        await relaunch.saveQueue()
        #expect(await server.scrobbles.isEmpty)
        session.stop()
    }
}
