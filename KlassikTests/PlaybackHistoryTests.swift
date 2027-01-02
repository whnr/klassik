import Foundation
import Testing

@testable import Klassik

@MainActor
struct PlaybackHistoryTests {
    private func item(_ id: String, count: Int = 2, album: Bool = false) -> QueueItem {
        let songs = (0..<count).map {
            Song(id: "\(id)-\($0)", title: "Movement \($0)", album: id, duration: 600, displayComposer: "Fixture")
        }
        let recording = WorkIndex.Recording(id: id, album: id, songs: songs, isAlbum: album)
        let work = WorkIndex.Work(id: id, title: id, composer: "Fixture", isTagged: false, recordings: [recording])
        return QueueItem(work: work, recording: recording)
    }

    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: UUID().uuidString))
    }

    @Test func localPlaySurvivesOfflineAndAnOlderSnapshot() async throws {
        let server = InMemoryServer(listeningDataKey: SubsonicClient.listeningDataKeyPrefix + UUID().uuidString)
        let defaults = try defaults()
        let item = item("first", count: 1)
        let song = item.recording.songs[0]
        let date = Date(timeIntervalSince1970: 1000)
        let history = PlaybackHistory(server: server, defaults: defaults, now: { date })
        await server.setFailure(true)
        history.hear(item: item, movement: 0, position: 239, duration: 600, enabled: true)
        #expect(history.projectedPlays(over: [song]).isEmpty)
        history.hear(item: item, movement: 0, position: 240, duration: 600, enabled: true)
        #expect(history.projectedPlays(over: [song]).first?.playCount == 1)
        await history.flush()
        #expect(await server.scrobbles.isEmpty)
        await server.setFailure(false)
        history.retryScrobbles()
        await history.flush()
        let relaunched = PlaybackHistory(server: server, defaults: defaults)
        #expect(relaunched.projectedPlays(over: [song]).first?.lastPlayed == date)
        #expect(PlaybackHistory.unsentPlayCount(in: defaults).count == 0)
        var received = song
        received.playCount = 1
        received.played = date.formatted(.iso8601)
        relaunched.confirmPlays(in: [received])
        #expect(relaunched.projectedPlays(over: [received]).isEmpty)
        #expect(relaunched.projectedPlays(over: [song]).isEmpty)
        relaunched.retryScrobbles()
        await relaunched.flush()
        #expect(await server.scrobbles == [song.id])
    }

    @Test func replaysReconcileOneAtATimeWithAServerClockAhead() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let item = item("first", count: 1)
        var song = item.recording.songs[0]
        song.playCount = 5
        song.played = "1970-01-01T01:00:00Z"
        var clock = Date(timeIntervalSince1970: 1000)
        let history = PlaybackHistory(server: server, defaults: defaults, now: { clock })
        history.playContext = { _ in (song, song.lastPlayed) }
        await server.setFailure(true)
        history.hear(item: item, movement: 0, position: 240, duration: 600, enabled: true)
        history.endListening()
        clock.addTimeInterval(0.1)
        history.hear(item: item, movement: 0, position: 240, duration: 600, enabled: true)
        #expect(history.projectedPlays(over: [song]).first?.playCount == 7)
        let newest = try #require(history.projectedPlays(over: [song]).first?.lastPlayed)
        let serverDate = try #require(song.lastPlayed)
        #expect(newest > serverDate)
        await history.flush()
        await server.setFailure(false)
        history.retryScrobbles()
        await history.flush()

        let relaunched = PlaybackHistory(server: server, defaults: defaults)
        #expect(relaunched.projectedPlays(over: [song]).first?.playCount == 7)
        song.playCount = 6
        #expect(relaunched.projectedPlays(over: [song]).first?.playCount == 7)
        relaunched.confirmPlays(in: [song])
        #expect(relaunched.projectedPlays(over: [song]).first?.playCount == 7)
        song.playCount = 7
        relaunched.confirmPlays(in: [song])
        #expect(relaunched.projectedPlays(over: [song]).isEmpty)
        song.playCount = 5
        #expect(relaunched.projectedPlays(over: [song]).isEmpty)
        #expect(await server.scrobbles.count == 2)
    }

    @Test func aLostScrobbleResponseDoesNotSendThePlayAgainAfterRelaunch() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let item = item("first", count: 1)
        let song = item.recording.songs[0]
        let date = Date(timeIntervalSince1970: 1000)
        let history = PlaybackHistory(server: server, defaults: defaults, now: { date })
        await server.loseNextScrobbleResponse()
        history.hear(item: item, movement: 0, position: 240, duration: 600, enabled: true)
        await history.flush()
        #expect(await server.scrobbles == [song.id])
        let relaunched = PlaybackHistory(server: server, defaults: defaults)
        relaunched.retryScrobbles()
        await relaunched.flush()
        #expect(await server.scrobbles == [song.id])
        let received = try #require(try await server.song(song.id))
        #expect(relaunched.projectedPlays(over: [received]).isEmpty)
        relaunched.confirmPlays(in: [received])
        #expect(relaunched.projectedPlays(over: [song]).isEmpty)
    }

    @Test func aReplayWaitsForAnUncertainWriteOfTheSameMovement() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let item = item("first", count: 1)
        let song = item.recording.songs[0]
        var clock = Date(timeIntervalSince1970: 1000)
        let history = PlaybackHistory(server: server, defaults: defaults, now: { clock })
        await server.loseNextScrobbleResponse()
        history.hear(item: item, movement: 0, position: 240, duration: 600, enabled: true)
        history.endListening()
        clock.addTimeInterval(0.1)
        history.hear(item: item, movement: 0, position: 240, duration: 600, enabled: true)
        await history.flush()
        #expect(await server.scrobbles == [song.id, song.id])
        var snapshot = song
        snapshot.playCount = 1
        snapshot.played = "1970-01-01T00:16:40Z"
        #expect(history.projectedPlays(over: [snapshot]).first?.playCount == 2)
        history.confirmPlays(in: [snapshot])
        #expect(history.projectedPlays(over: [snapshot]).first?.playCount == 2)
        snapshot.playCount = 2
        history.confirmPlays(in: [snapshot])
        #expect(history.projectedPlays(over: [snapshot]).isEmpty)
    }

    @Test func savesAndRestoresItemBoundariesAndMilliseconds() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let first = item("first")
        let album = item("album", count: 3, album: true)
        let history = PlaybackHistory(server: server, defaults: defaults)
        history.save(items: [first, album, first], movement: 1, position: 12.345)
        await history.flush()
        let saved = try #require(await server.queue)
        #expect(saved.current == "first-1")
        #expect(saved.position == 12_345)
        #expect(
            saved.entry?.map(\.id) == ["first-0", "first-1", "album-0", "album-1", "album-2", "first-0", "first-1"])
        let nextLaunch = PlaybackHistory(server: server, defaults: defaults)
        let restored = try #require(try await nextLaunch.restore())
        #expect(restored.items.map(\.id) == [first.id, album.id, first.id])
        #expect(restored.items[1].recording.isAlbum)
        #expect(restored.movement == 1)
        #expect(abs(restored.position - 12.345) < 0.001)
    }

    @Test func interruptedQueueSaveSurvivesRelaunch() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let first = item("first")
        let history = PlaybackHistory(server: server, defaults: defaults)
        history.save(items: [first], movement: 0, position: 1)
        await history.flush()
        await server.setSaveError(URLError(.cancelled))
        history.save(items: [first], movement: 1, position: 3)
        await history.flush()
        // The server lost its queue while the background request was interrupted.
        await server.setQueue(nil)
        await server.setSaveError(nil)

        let nextLaunch = PlaybackHistory(server: server, defaults: defaults)
        let restored = try #require(try await nextLaunch.restore())
        #expect(restored.items.map(\.id) == [first.id])
        #expect(restored.movement == 1)
        #expect(restored.position == 3)
        await nextLaunch.flush()
        #expect(await server.queue?.current == "first-1")
        #expect(await server.queue?.position == 3000)

        // Once the write reaches the server, a change from another client takes precedence.
        await server.setQueue(nil)
        let laterLaunch = PlaybackHistory(server: server, defaults: defaults)
        #expect(try await laterLaunch.restore() == nil)
    }

    @Test func interruptedQueueClearSurvivesRelaunch() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let history = PlaybackHistory(server: server, defaults: defaults)
        history.save(items: [item("first")], movement: 0, position: 1)
        await history.flush()
        await server.setSaveError(URLError(.cancelled))
        history.save(items: [], movement: 0, position: 0)
        await history.flush()
        await server.setSaveError(nil)

        let nextLaunch = PlaybackHistory(server: server, defaults: defaults)
        #expect(try await nextLaunch.restore() == nil)
        await nextLaunch.flush()
        #expect(await server.queue?.entry?.isEmpty == true)
    }

    @Test(arguments: [false, true])
    func newerServerQueueWinsOverPendingSave(lostAnswer: Bool) async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let first = item("first")
        let history = PlaybackHistory(server: server, defaults: defaults, now: { Date(timeIntervalSince1970: 1000) })
        await server.setSaveError(URLError(.cancelled))
        history.save(items: [first], movement: 0, position: 1)
        await history.flush()
        if lostAnswer {
            await server.setQueue(
                ServerPlayQueue(current: "first-0", position: 1000, entry: first.recording.songs))
        }
        let other = item("other")
        await server.setQueue(
            ServerPlayQueue(
                current: "other-1", position: 2000, entry: other.recording.songs, changed: "1970-01-01T00:20:00.123Z"))
        await server.setSaveError(nil)
        let nextLaunch = PlaybackHistory(server: server, defaults: defaults)
        let restored = try #require(try await nextLaunch.restore())
        #expect(restored.items.flatMap(\.recording.songs).map(\.id) == ["other-0", "other-1"])
        #expect(restored.movement == 1)
        #expect(restored.position == 2)
        await nextLaunch.flush()
        #expect(await server.savedQueues.isEmpty)
        await server.setQueue(nil)
        #expect(try await nextLaunch.restore() == nil)
    }

    @Test func foregroundRetryKeepsNewerServerQueue() async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(
            server: server, defaults: try defaults(), now: { Date(timeIntervalSince1970: 1000) })
        await server.setSaveError(URLError(.notConnectedToInternet))
        history.save(items: [item("first")], movement: 0, position: 1)
        await history.flush()
        let other = item("other")
        await server.setQueue(
            ServerPlayQueue(
                current: "other-0", position: 0, entry: other.recording.songs, changed: "1970-01-01T00:20:00Z"))
        await server.setSaveError(nil)
        await history.retryQueue()
        await history.flush()
        #expect(await server.savedQueues.isEmpty)
        #expect(history.trouble == nil)
        await server.setQueue(nil)
        #expect(try await history.restore() == nil)
    }

    @Test func equalQueueAcknowledgesLostAnswer() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let first = item("first")
        let history = PlaybackHistory(server: server, defaults: defaults)
        await server.setSaveError(URLError(.cancelled))
        history.save(items: [first], movement: 1, position: 3)
        await history.flush()
        await server.setQueue(
            ServerPlayQueue(current: "first-1", position: 3000, entry: first.recording.songs))
        await server.setSaveError(nil)
        let nextLaunch = PlaybackHistory(server: server, defaults: defaults)
        let restored = try #require(try await nextLaunch.restore())
        #expect(restored.items.map(\.id) == [first.id])
        #expect(restored.position == 3)
        await nextLaunch.flush()
        #expect(await server.savedQueues.isEmpty)
        await server.setQueue(nil)
        #expect(try await nextLaunch.restore() == nil)
    }

    @Test func unansweredReadRestoresPendingQueue() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let first = item("first")
        let history = PlaybackHistory(server: server, defaults: defaults)
        await server.setFailure(true)
        history.save(items: [first], movement: 1, position: 3)
        await history.flush()
        let nextLaunch = PlaybackHistory(server: server, defaults: defaults)
        let restored = try #require(try await nextLaunch.restore())
        #expect(restored.items.map(\.id) == [first.id])
        #expect(restored.position == 3)
        await nextLaunch.flush()
        #expect(await server.savedQueues.isEmpty)
        await server.setFailure(false)
        await nextLaunch.retryQueue()
        await nextLaunch.flush()
        #expect(await server.queue?.current == "first-1")
    }

    @Test func pendingQueueStaysWithItsAccount() async throws {
        let defaults = try defaults()
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: defaults)
        await server.setFailure(true)
        history.save(items: [item("private")], movement: 0, position: 1)
        await history.flush()
        let other = InMemoryServer()
        let otherHistory = PlaybackHistory(server: other, defaults: defaults)
        #expect(try await otherHistory.restore() == nil)
        await otherHistory.retryQueue()
        await otherHistory.flush()
        #expect(await other.savedQueues.isEmpty)
        await server.setFailure(false)
        let nextLaunch = PlaybackHistory(server: server, defaults: defaults)
        #expect(try await nextLaunch.restore()?.position == 1)
        await nextLaunch.flush()
        #expect(await server.queue?.current == "private-0")
    }

    @Test func overlappingSavesKeepTheNewerPendingCopy() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let history = PlaybackHistory(server: server, defaults: defaults)
        await server.suspendSave()
        history.save(items: [item("first")], movement: 0, position: 1)
        while !(await server.isSaving) { await Task.yield() }
        let second = item("second")
        history.save(items: [second], movement: 1, position: 3)
        await server.setSaveError(URLError(.cancelled))
        await server.releaseSave()
        await history.flush()
        await server.setSaveError(nil)
        let nextLaunch = PlaybackHistory(server: server, defaults: defaults)
        let restored = try #require(try await nextLaunch.restore())
        #expect(restored.items.map(\.id) == [second.id])
        #expect(restored.position == 3)
        await nextLaunch.flush()
        #expect(await server.queue?.current == "second-1")
    }

    @Test func resetLaunchRemovesPendingQueues() async throws {
        let server = InMemoryServer(listeningDataKey: "player.queue.fixture|listener")
        let defaults = try defaults()
        let history = PlaybackHistory(server: server, defaults: defaults)
        await server.setFailure(true)
        history.save(items: [item("first")], movement: 0, position: 1)
        await history.flush()
        PlaybackHistory.resetPendingQueues(in: defaults)
        await server.setFailure(false)
        let nextLaunch = PlaybackHistory(server: server, defaults: defaults)
        #expect(try await nextLaunch.restore() == nil)
        await nextLaunch.flush()
        #expect(await server.savedQueues.isEmpty)
    }

    @Test func serverQueueWinsAndKeepsItsOrder() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let history = PlaybackHistory(server: server, defaults: defaults)
        history.save(items: [item("old")], movement: 0, position: 1)
        await history.flush()
        let songs = [
            Song(id: "b", title: "B", album: "Album", duration: 10, works: [.init(name: "Work")]),
            Song(id: "a", title: "A", album: "Album", duration: 10, works: [.init(name: "Work")]),
            Song(id: "c", title: "C", album: "Other", duration: 20),
        ]
        await server.setQueue(ServerPlayQueue(current: "a", position: 3000, entry: songs))
        let index = WorkIndex(songs: songs)
        let restored = try #require(try await history.restore { index.album($0) })
        #expect(restored.items.flatMap(\.recording.songs).map(\.id) == ["b", "a", "c"])
        #expect(restored.items.count == 2)
        #expect(restored.items.allSatisfy { $0.recording.isAlbum })
        #expect(Page(playing: restored.items[0]) == .album("Album"))
        #expect(restored.movement == 1)
        #expect(restored.position == 3)
    }

    @Test(arguments: [false, true])
    func savedQueueWithUncreditedTracksRestoresThroughItsAlbum(mixed: Bool) async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try defaults())
        let songs = [
            Song(id: "b", title: "B", album: "Mystery", duration: 10, displayComposer: mixed ? "Fixture" : nil),
            Song(id: "a", title: "A", album: "Mystery", duration: 10),
        ]
        let album = try #require(WorkIndex.album(songs))
        var recording = album.recording
        recording.songs = songs
        recording.isAlbum = false
        let item = QueueItem(work: album.work, recording: recording)
        history.save(items: [item], movement: 1, position: 3)
        await history.flush()
        let index = WorkIndex(songs: songs)
        let restored = try #require(try await history.restore { index.album($0) })
        let first = try #require(restored.items.first)
        #expect(first.id == item.id)
        #expect(first.recording.isAlbum)
        #expect(first.recording.id == index.album("Mystery")?.recording.id)
        #expect(first.recording.songs.map(\.id) == ["b", "a"])
        #expect(Page(playing: first) == .album("Mystery"))
        #expect(restored.movement == 1)
        #expect(restored.position == 3)
    }

    @Test(arguments: [false, true], [false, true])
    func partOfAnAlbumRestoresWithoutTheAlbumIdentity(local: Bool, tagged: Bool) async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try defaults())
        let songs = (1...4).map { track in
            Song(
                id: "t\(track)", title: "Track \(track)", album: "Mystery", track: track, duration: 10,
                displayComposer: track < 3 ? "Fixture" : nil,
                works: tagged ? [.init(name: "Lost Piece", musicBrainzId: "lost")] : nil)
        }
        let queued = Array(songs.suffix(2))
        // An earlier build gave the uncredited tracks this work and recording.
        let oldKey = tagged ? "mbid:lost" : "album:Unknown Composer|Mystery"
        let recording = WorkIndex.Recording(id: "\(oldKey)|Mystery", album: "Mystery", songs: queued)
        let work = WorkIndex.Work(
            id: oldKey, title: "Mystery", composer: Song.unknownComposer, isTagged: tagged, recordings: [recording])
        let item = QueueItem(work: work, recording: recording)
        if local {
            history.save(items: [item], movement: 1, position: 3)
            await history.flush()
        } else {
            await server.setQueue(ServerPlayQueue(current: "t4", position: 3000, entry: queued))
        }
        let index = WorkIndex(songs: songs)
        let restored = try #require(try await history.restore { index.album($0) })
        let first = try #require(restored.items.first)
        #expect(restored.items.count == 1)
        #expect(!local || first.id == item.id)
        #expect(!first.recording.isAlbum)
        #expect(first.recording.id != index.album("Mystery")?.recording.id)
        #expect(first.recording.id == index.albumOnlyWorks.first?.recordings.first?.id)
        #expect(first.work.id == index.albumOnlyWorks.first?.id)
        #expect(first.recording.songs.map(\.id) == ["t3", "t4"])
        #expect(Page(playing: first) == .album("Mystery"))
        #expect(restored.movement == 1)
        #expect(restored.position == 3)
    }

    @Test func restoreDropsFinishedItemsAndClampsPosition() async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try defaults())
        let first = item("first")
        let second = item("second")
        history.save(items: [first, second], movement: 0, position: 0)
        await history.flush()
        let songs = [first, second].flatMap(\.recording.songs)
        await server.setQueue(ServerPlayQueue(current: "second-1", position: 900_000, entry: songs))
        let restored = try #require(try await history.restore())
        #expect(restored.items.map(\.id) == [second.id])
        #expect(restored.movement == 1)
        #expect(restored.position == 600)
    }

    @Test func writesKeepOrderAndAnEmptyQueueClearsTheServer() async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try defaults())
        history.save(items: [item("first")], movement: 0, position: 0)
        history.save(items: [item("second")], movement: 1, position: 10)
        history.save(items: [], movement: 0, position: 0)
        await history.flush()
        #expect(await server.savedQueues == [["first-0", "first-1"], ["second-0", "second-1"], []])
        #expect(try await history.restore() == nil)
    }

    @Test func accountDataStaysSeparate() async throws {
        let defaults = try defaults()
        let first = InMemoryServer()
        let second = InMemoryServer()
        let history = PlaybackHistory(server: first, defaults: defaults)
        history.save(items: [item("private", album: true)], movement: 0, position: 1)
        await history.flush()
        #expect(try await PlaybackHistory(server: second, defaults: defaults).restore() == nil)
    }

    @Test(arguments: [(10.0, 5.0), (600.0, 240.0)])
    func submitsOnceAtTheThreshold(duration: Double, threshold: Double) async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try defaults())
        let item = item("first")
        history.begin(item: item, movement: 0, position: 0)
        history.hear(item: item, movement: 0, position: threshold - 1, duration: duration, enabled: true)
        await history.flush()
        #expect(await server.scrobbles.isEmpty)
        history.hear(item: item, movement: 0, position: threshold, duration: duration, enabled: true)
        history.hear(item: item, movement: 0, position: duration, duration: duration, enabled: true)
        await history.flush()
        #expect(await server.scrobbles == ["first-0"])
    }

    @Test func seeksDoNotCountAndEachMovementCanCount() async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try defaults())
        let item = item("first")
        history.begin(item: item, movement: 0, position: 0)
        history.hear(item: item, movement: 0, position: 10, duration: 600, enabled: true)
        history.begin(item: item, movement: 0, position: 590)
        history.hear(item: item, movement: 0, position: 600, duration: 600, enabled: true)
        await history.flush()
        #expect(await server.scrobbles.isEmpty)
        history.begin(item: item, movement: 1, position: 0)
        history.hear(item: item, movement: 1, position: 240, duration: 600, enabled: true)
        await history.flush()
        #expect(await server.scrobbles == ["first-1"])
    }

    @Test func disabledPlaybackDoesNotCountAfterEnabling() async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try defaults())
        let item = item("first")
        history.begin(item: item, movement: 0, position: 0)
        history.hear(item: item, movement: 0, position: 400, duration: 600, enabled: false)
        history.hear(item: item, movement: 0, position: 600, duration: 600, enabled: true)
        await history.flush()
        #expect(await server.scrobbles.isEmpty)
    }

    @Test func scrobblesOffWritesNoListenData() async throws {
        let server = InMemoryServer()
        let store = try defaults()
        let history = PlaybackHistory(server: server, defaults: store)
        let item = item("first")
        history.begin(item: item, movement: 0, position: 0)
        history.hear(item: item, movement: 0, position: 600, duration: 600, enabled: false)
        await history.flush()
        #expect(await server.scrobbles.isEmpty)
        let saved = store.data(forKey: server.listeningDataKey + ".scrobbles")
        #expect(saved == nil || saved == Data("[]".utf8))
    }

    @Test func delayedResumeUsesTheFirstPlaybackAdvance() async throws {
        let server = InMemoryServer()
        var clock = Date(timeIntervalSince1970: 28_800)
        let history = PlaybackHistory(server: server, defaults: try defaults(), now: { clock })
        let item = item("first")
        history.begin(item: item, movement: 0, position: 12)
        clock = Date(timeIntervalSince1970: 64_800)
        history.hear(item: item, movement: 0, position: 12, duration: 600, enabled: true)
        #expect(await server.scrobbleTimes.isEmpty)
        clock.addTimeInterval(1)
        let started = clock
        history.hear(item: item, movement: 0, position: 13, duration: 600, enabled: true)
        history.begin(item: item, movement: 0, position: 30)
        clock.addTimeInterval(300)
        history.hear(item: item, movement: 0, position: 269, duration: 600, enabled: true)
        await history.flush()
        #expect(await server.scrobbleTimes == [started])
    }

    @Test func queueSavesPreserveFailedScrobbles() async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try defaults())
        let item = item("first")
        var reported: ServerTrouble?
        history.onTrouble = { reported = $0 }
        await server.setScrobbleFailure(true)
        history.begin(item: item, movement: 0, position: 0)
        history.hear(item: item, movement: 0, position: 240, duration: 600, enabled: true)
        history.save(items: [item], movement: 0, position: 240)
        await history.flush()
        #expect(history.trouble != nil)
        #expect(reported == history.trouble)
        #expect(await server.queue?.position == 240_000)
        await server.setScrobbleFailure(false)
        history.hear(item: item, movement: 0, position: 500, duration: 600, enabled: true)
        await history.flush()
        #expect(await server.scrobbles.isEmpty)
        #expect(history.trouble != nil)
        history.begin(item: item, movement: 1, position: 0)
        history.hear(item: item, movement: 1, position: 240, duration: 600, enabled: true)
        await history.flush()
        #expect(history.trouble == nil)
        #expect(reported == nil)
        #expect(await server.scrobbles == ["first-0", "first-1"])
    }

    @Test func successfulScrobblesPreserveFailedQueueSaves() async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try defaults())
        let item = item("first")
        await server.setFailure(true)
        history.save(items: [item], movement: 0, position: 0)
        await history.flush()
        await server.setFailure(false)
        history.begin(item: item, movement: 0, position: 0)
        history.hear(item: item, movement: 0, position: 240, duration: 600, enabled: true)
        await history.flush()
        #expect(await server.scrobbles == ["first-0"])
        #expect(history.trouble != nil)
        history.save(items: [item], movement: 0, position: 240)
        await history.flush()
        #expect(history.trouble == nil)
    }

    @Test func offlinePlaysPersistBeforeSendingAndReconnectWithOriginalTimes() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        var clock = Date(timeIntervalSince1970: 1000)
        let history = PlaybackHistory(server: server, defaults: defaults, now: { clock })
        let first = item("first")
        await server.setFailure(true)
        for _ in 0..<2 {
            history.begin(item: first, movement: 0, position: 0)
            history.hear(item: first, movement: 0, position: 240, duration: 600, enabled: true)
            history.endListening()
            clock.addTimeInterval(600)
        }
        #expect(defaults.data(forKey: server.listeningDataKey + ".scrobbles") != nil)
        await history.flush()
        #expect(await server.scrobbles.isEmpty)
        // A play that cannot reach the server waits quietly: one status, no notice for each play.
        #expect(history.trouble == .unreachable)
        await server.setFailure(false)
        history.retryScrobbles()
        history.retryScrobbles()
        await history.flush()
        #expect(await server.scrobbles == ["first-0", "first-0"])
        #expect(await server.scrobbleTimes == [Date(timeIntervalSince1970: 1000), Date(timeIntervalSince1970: 1600)])
        #expect(history.trouble == nil)
        history.retryScrobbles()
        await history.flush()
        #expect(await server.scrobbles.count == 2)
    }

    @Test func relaunchRetainsPendingPlaysAndSeparatesAccounts() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let history = PlaybackHistory(server: server, defaults: defaults)
        await server.setFailure(true)
        history.hear(item: item("first"), movement: 0, position: 240, duration: 600, enabled: true)
        await history.flush()
        let other = InMemoryServer()
        let otherHistory = PlaybackHistory(server: other, defaults: defaults)
        otherHistory.retryScrobbles()
        await otherHistory.flush()
        #expect(await other.scrobbles.isEmpty)
        await server.setFailure(false)
        let relaunched = PlaybackHistory(server: server, defaults: defaults)
        relaunched.retryScrobbles()
        await relaunched.flush()
        #expect(await server.scrobbles == ["first-0"])
        let thirdLaunch = PlaybackHistory(server: server, defaults: defaults)
        thirdLaunch.retryScrobbles()
        await thirdLaunch.flush()
        #expect(await server.scrobbles == ["first-0"])
    }

    @Test func serverRefusalRetainsOnlyTheRefusedEventAcrossRelaunch() async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let history = PlaybackHistory(server: server, defaults: defaults)
        await server.refuseSongs(["first-0"])
        history.hear(item: item("first"), movement: 0, position: 240, duration: 600, enabled: true)
        history.hear(item: item("first"), movement: 1, position: 240, duration: 600, enabled: true)
        await history.flush()
        #expect(history.trouble != nil)
        #expect(await server.scrobbles == ["first-1"])
        let relaunched = PlaybackHistory(server: server, defaults: defaults)
        relaunched.retryScrobbles()
        await relaunched.flush()
        #expect(relaunched.trouble != nil)
        #expect(await server.scrobbles == ["first-1"])
        await server.refuseSongs([])
        relaunched.retryScrobbles()
        await relaunched.flush()
        #expect(relaunched.trouble == nil)
        #expect(await server.scrobbles == ["first-1", "first-0"])
    }

    @Test func playsDuringAnInFlightSendRemainQueued() async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try defaults())
        await server.suspendScrobble()
        history.hear(item: item("first"), movement: 0, position: 240, duration: 600, enabled: true)
        while !(await server.isScrobbling) { await Task.yield() }
        history.hear(item: item("second"), movement: 0, position: 240, duration: 600, enabled: true)
        history.retryScrobbles()
        await server.releaseScrobble()
        await history.flush()
        #expect(await server.scrobbles == ["first-0", "second-0"])
        #expect(await server.scrobbleAttempts == ["first-0", "second-0"])
    }

    @Test(arguments: [-1, 0, 1])
    func retentionKeepsNewestPlaysThroughLoadingInsertionAndRelaunch(overflow: Int) async throws {
        let server = InMemoryServer()
        let defaults = try defaults()
        let key = server.listeningDataKey + ".scrobbles"
        let limit = PlaybackHistory.scrobbleLimit
        let events = (0..<(limit + overflow)).map { index in
            ["token": UUID().uuidString, "song": "song-\(index)", "started": Double(index)] as [String: Any]
        }
        defaults.set(try JSONSerialization.data(withJSONObject: events), forKey: key)
        let history = PlaybackHistory(server: server, defaults: defaults)
        func savedSongs() throws -> [String] {
            let data = try #require(defaults.data(forKey: key))
            let saved = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            return saved.compactMap { $0["song"] as? String }
        }
        #expect(try savedSongs() == (max(0, overflow)..<(limit + overflow)).map { "song-\($0)" })
        await server.setFailure(true)
        history.hear(item: item("new"), movement: 0, position: 240, duration: 600, enabled: true)
        #expect(try savedSongs().count == limit)
        #expect(try savedSongs().first == "song-\(overflow + 1)")
        #expect(try savedSongs().last == "new-0")
        await history.flush()
        let relaunched = PlaybackHistory(server: server, defaults: defaults)
        #expect(try savedSongs().count == limit)
        await server.setFailure(false)
        relaunched.retryScrobbles()
        await relaunched.flush()
        let expected = ((overflow + 1)..<(limit + overflow)).map { "song-\($0)" } + ["new-0"]
        #expect(await server.scrobbles == expected)
        relaunched.confirmPlays(
            in: expected.map { id in
                var song = Song(id: id, title: id)
                song.played = Date.distantFuture.formatted(.iso8601)
                song.playCount = 1
                return song
            })
        #expect(try savedSongs().isEmpty)
    }

    @Test func reportsFailureAndRecoversOnTheNextSave() async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try defaults())
        await server.setFailure(true)
        history.save(items: [item("first")], movement: 0, position: 0)
        await history.flush()
        #expect(history.trouble != nil)
        await server.setFailure(false)
        history.save(items: [item("first")], movement: 0, position: 12)
        await history.flush()
        #expect(history.trouble == nil)
        #expect(await server.queue?.position == 12_000)
    }
}
