import Foundation
import KlassikEngine
import Testing

@testable import Klassik

@MainActor
struct TrackStoreTests {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    let client = SubsonicClient(
        credentials: ServerCredentials(url: URL(string: "https://music.example.org")!, username: "joe", password: "x"))

    /// Remembers which tracks the store asked the server for.
    @MainActor final class Requests {
        var ids: [String] = []
        var failing: Set<String> = []
    }

    @MainActor private final class Connection {
        var connected = false
        var release: CheckedContinuation<Void, Never>?
    }

    func makeStore(_ requests: Requests = Requests(), limit: Int64? = nil) throws -> TrackStore {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        if let limit { defaults.set(limit, forKey: "store.cacheLimit") }
        return TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { song, _ in
                requests.ids.append(song.id)
                if requests.failing.contains(song.id) { throw SubsonicError.http(status: 500) }
                let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try Data(count: 100).write(to: file)
                return file
            })
    }

    func song(_ id: String) -> Song { Song(id: id, title: "Track \(id)", suffix: "mp3") }

    @Test func anOfflineDownloadWaitsWithoutContactingTheServer() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let requests = Requests()
        let store = try makeStore(requests)
        let recording = recording("offline", ["a"])
        store.networkAllowed = false
        store.download(recording, title: "Offline", client: client)
        await settle(store)
        #expect(requests.ids.isEmpty)
        #expect(!store.isOffline(recording))
        store.networkAllowed = true
        store.resumeDownloads(client: client)
        await settle(store)
        #expect(requests.ids == ["a"])
        #expect(store.isOffline(recording))
    }

    func recording(_ id: String, _ songIDs: [String]) -> WorkIndex.Recording {
        WorkIndex.Recording(id: id, album: "Album", songs: songIDs.map(song))
    }

    /// Waits until no download runs.
    func settle(_ store: TrackStore) async {
        for _ in 0..<500 where store.isRunning {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Writes a fake track. A later `age` means an older file.
    func write(_ id: String, in folder: String, bytes: Int, age: TimeInterval = 0) throws {
        let url = root.appending(path: folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let file = url.appending(path: "\(id).mp3")
        // Cache eviction reads file lengths. Sparse fixtures keep those lengths without blocking unrelated cancellation tests.
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(bytes))
        try FileManager.default.setAttributes(
            [.modificationDate: Date.now - age], ofItemAtPath: file.path(percentEncoded: false))
    }

    func exists(_ id: String, in folder: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appending(path: "\(folder)/\(id).mp3").path())
    }

    /// The trim of MP3 padding reads only complete files, and a lookup leaves the cache order alone.
    @Test func aCompleteFileIsFoundWithoutTouchingIt() throws {
        try write("a", in: "cache", bytes: 100, age: 60)
        try write("b", in: "support/downloads", bytes: 100)
        let store = try makeStore()
        defer { store.clearAll() }
        let cached = root.appending(path: "cache/a.mp3")
        let before = try FileManager.default.attributesOfItem(atPath: cached.path(percentEncoded: false))
        #expect(store.completeFile(song("a").playbackTrack)?.path() == cached.path())
        #expect(
            store.completeFile(song("b").playbackTrack)?.path()
                == root.appending(path: "support/downloads/b.mp3").path())
        #expect(store.completeFile(song("c").playbackTrack) == nil)
        let after = try FileManager.default.attributesOfItem(atPath: cached.path(percentEncoded: false))
        #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date)
    }

    @Test func aCachedTrackAlreadyKeptUnderApplicationSupportDoesNotFailWith516() async throws {
        try write("a", in: "cache", bytes: 100)
        try write("a", in: "Application Support/downloads", bytes: 100)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"),
            downloadFolder: root.appending(path: "Application Support/downloads"), defaults: defaults,
            fetch: { _, _ in throw SubsonicError.http(status: 500) })
        defer { store.clearAll() }
        store.download(recording("r1", ["a"]), title: "Work", client: client)
        await settle(store)
        #expect(store.failures.isEmpty)
        #expect(store.downloads.map(\.id) == ["r1"])
    }

    @Test func aDownloadUnderApplicationSupportPlaysWithoutAnotherRequest() async throws {
        try write("a", in: "Application Support/downloads", bytes: 100)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"),
            downloadFolder: root.appending(path: "Application Support/downloads"), defaults: defaults,
            fetch: { _, _ in throw SubsonicError.http(status: 500) })
        defer { store.clearAll() }
        let file = try await store.file(for: song("a"), client: client)
        #expect(file == root.appending(path: "Application Support/downloads/a.mp3"))
    }

    @Test func aDownloadListsTheRecordingWhenPlaybackCachesALaterMovement() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let requests = Requests()
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"),
            downloadFolder: root.appending(path: "Application Support/downloads"), defaults: defaults,
            fetch: { song, _ in
                requests.ids.append(song.id)
                // Playback can publish its cache file while the separate background download loads this movement.
                if song.id == "b" { try write("b", in: "cache", bytes: 100) }
                let file = root.appending(path: UUID().uuidString)
                try Data(count: 100).write(to: file)
                return file
            })
        defer { store.clearAll() }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store.download(recording("r1", ["a", "b"]), title: "Work", client: client)
        await settle(store)
        #expect(store.failures.isEmpty)
        #expect(store.downloads.map(\.id) == ["r1"])
        #expect(requests.ids == ["a", "b"])
    }

    @Test func progressCountsBytesBeforeTheFirstTrackFinishes() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults, transport: { _, _, _ in })
        defer { store.clearAll() }
        var small = song("a")
        small.size = 100
        var large = song("b")
        large.size = 900
        let recording = WorkIndex.Recording(id: "r1", album: "Album", songs: [small, large])
        let transfer = store.transfer(for: small, client: client)
        transfer.begin(length: 100, validator: nil)
        store.download(recording, title: "Work", client: client)
        transfer.append(Data(count: 50))
        for _ in 0..<100 where store.progress["r1"] == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(abs((store.progress["r1"] ?? -1) - 0.05) < 0.001)
        transfer.append(Data(count: 50))
        transfer.finish(nil)
        for _ in 0..<100 where store.transfers["b"] == nil { try await Task.sleep(for: .milliseconds(10)) }
        let next = try #require(store.transfers["b"])
        next.begin(length: 900, validator: nil)
        next.append(Data(count: 400))
        for _ in 0..<100 where (store.progress["r1"] ?? 0) < 0.5 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(abs((store.progress["r1"] ?? -1) - 0.5) < 0.001)
        next.append(Data(count: 500))
        next.finish(nil)
        await settle(store)
        #expect(store.downloads.map(\.id) == ["r1"])
    }

    @Test func backgroundProgressCountsBytesBeforeTheFileArrives() async throws {
        let counts = DownloadProgress()
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            background: { _, _ in
                try await Task.sleep(for: .seconds(30))
                throw CancellationError()
            }, backgroundProgress: { id, _ in counts.snapshot(id) })
        defer { store.clearAll() }
        var small = song("a")
        small.size = 100
        var large = song("b")
        large.size = 900
        counts.update("a", received: 50, expected: 100)
        store.download(
            WorkIndex.Recording(id: "r1", album: "Album", songs: [small, large]), title: "Work", client: client)
        for _ in 0..<100 where store.progress["r1"] == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(abs((store.progress["r1"] ?? -1) - 0.05) < 0.001)
    }

    @Test func offlineFollowsBothFolders() throws {
        try write("c1", in: "cache", bytes: 10)
        try write("d1", in: "support/downloads", bytes: 20)
        let store = try makeStore()
        #expect(store.offline == ["c1", "d1"])
        #expect(store.cacheBytes == 10)
    }

    @Test func fullCacheDropsTheOldestTracks() throws {
        try write("old", in: "cache", bytes: 600_000_000, age: 300)
        try write("middle", in: "cache", bytes: 600_000_000, age: 200)
        try write("new", in: "cache", bytes: 600_000_000, age: 100)
        try write("kept", in: "support/downloads", bytes: 3_000_000_000)
        let store = try makeStore()
        store.cacheLimit = 1_300_000_000
        #expect(!exists("old", in: "cache"))
        #expect(exists("middle", in: "cache"))
        #expect(exists("new", in: "cache"))
        #expect(exists("kept", in: "support/downloads"))
        #expect(store.offline == ["middle", "new", "kept"])
    }

    @Test func trackThatPlaysNowStaysEvenIfOldest() throws {
        try write("playing", in: "cache", bytes: 600_000_000, age: 300)
        try write("other", in: "cache", bytes: 600_000_000, age: 100)
        // Setting the limit would drop the oldest file at once, so the store starts with it.
        let store = try makeStore(limit: 700_000_000)
        store.evict(keeping: root.appending(path: "cache/playing.mp3"))
        #expect(exists("playing", in: "cache"))
        #expect(!exists("other", in: "cache"))
    }

    @Test func clearCacheKeepsDownloads() throws {
        try write("c1", in: "cache", bytes: 10)
        try write("d1", in: "support/downloads", bytes: 10)
        let store = try makeStore()
        store.clearCache()
        #expect(store.offline == ["d1"])
        #expect(store.cacheBytes == 0)
    }

    @Test func clearAllRemovesEverything() throws {
        try write("c1", in: "cache", bytes: 10)
        try write("d1", in: "support/downloads", bytes: 10)
        let store = try makeStore()
        store.clearAll()
        #expect(store.offline.isEmpty)
        #expect(store.downloads.isEmpty)
        #expect(!exists("d1", in: "support/downloads"))
    }

    @Test func limitIsKeptOnDevice() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults
        ).cacheLimit = 3 * TrackStore.gigabyte
        let again = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults)
        #expect(again.cacheLimit == 3 * TrackStore.gigabyte)
    }

    @Test func playingATrackFetchesItIntoTheCacheOnce() async throws {
        let requests = Requests()
        let store = try makeStore(requests)
        let first = try await store.file(for: song("a"), client: client)
        let second = try await store.file(for: song("a"), client: client)
        #expect(first == second)
        #expect(requests.ids == ["a"])
        #expect(exists("a", in: "cache"))
        #expect(store.isOffline(song("a")))
        #expect(store.cacheBytes == 100)
    }

    @Test func fetchedTrackPushesOutTheOldestCachedTrack() async throws {
        try write("old", in: "cache", bytes: 100, age: 500)
        let store = try makeStore()
        store.cacheLimit = 150
        _ = try await store.file(for: song("new"), client: client)
        #expect(!exists("old", in: "cache"))
        #expect(exists("new", in: "cache"))
    }

    @Test func playingACachedTrackMakesItRecent() async throws {
        try write("a", in: "cache", bytes: 100, age: 500)
        try write("b", in: "cache", bytes: 100, age: 300)
        let store = try makeStore()
        _ = try await store.file(for: song("a"), client: client)
        store.cacheLimit = 100
        #expect(exists("a", in: "cache"))
        #expect(!exists("b", in: "cache"))
    }

    @Test func downloadedTrackPlaysFromTheDownloadFolder() async throws {
        try write("a", in: "support/downloads", bytes: 10)
        let requests = Requests()
        let store = try makeStore(requests)
        let file = try await store.file(for: song("a"), client: client)
        #expect(file.path().contains("support/downloads"))
        #expect(requests.ids.isEmpty)
    }

    @Test func fetchFailureLeavesNothingBehind() async throws {
        let requests = Requests()
        requests.failing = ["a"]
        let store = try makeStore(requests)
        await #expect(throws: SubsonicError.self) { try await store.file(for: song("a"), client: client) }
        #expect(store.offline.isEmpty)
        #expect(store.cacheBytes == 0)
    }

    @Test func downloadStoresEveryTrackAndTheManifest() async throws {
        let store = try makeStore()
        let recording = recording("r1", ["a", "b", "c"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(store.isDownloaded(recording))
        #expect(store.isOffline(recording))
        #expect(store.downloads.map(\.title) == ["Work"])
        #expect(store.downloads.first?.songIDs == ["a", "b", "c"])
        #expect(store.downloadBytes == 300)
        #expect(store.failures.isEmpty)
        #expect(exists("a", in: "support/downloads") && exists("c", in: "support/downloads"))
    }

    // MARK: Odd role tags

    /// A track of one sonata. `role` is the role tag of its only composer, without a composer text.
    private func sonata(_ id: String, track: Int, role: String?) -> Song {
        Song(
            id: id, title: "Track \(track)", album: "disc", albumId: "disc", track: track, discNumber: 1, suffix: "mp3",
            contributors: role.map { [RolesTests.who($0, "Clara Fixture")] }, works: [.init(name: "Sonata")])
    }

    private func sonataRecording(_ id: String, _ songs: [Song]) -> WorkIndex.Recording {
        WorkIndex.Recording(id: id, album: "disc", songs: songs)
    }

    private static let uncredited = "work:Unknown Composer|Sonata|disc"
    private static let credited = "work:Clara Fixture|Sonata|disc"

    @Test func aDownloadFollowsTheComposerOfAnOddRoleTag() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let songs = [
            sonata("a", track: 1, role: "Composer "), sonata("b", track: 2, role: "composer"),
            sonata("c", track: 3, role: nil),
        ]
        let store = try makeStore()
        store.download(sonataRecording(Self.uncredited, [songs[0], songs[2]]), title: "Sonata", client: client)
        store.download(sonataRecording(Self.credited, [songs[1]]), title: "Sonata", client: client)
        await settle(store)
        let index = WorkIndex(songs: songs)
        store.moveDownloads(in: index)
        let moved = store.downloads
        #expect(Set(moved.map(\.id)) == [Self.uncredited, Self.credited])
        #expect(moved.first { $0.id == Self.credited }?.songIDs == ["a", "b"])
        #expect(moved.first { $0.id == Self.credited }?.bytes == 200)
        #expect(moved.first { $0.id == Self.uncredited }?.songIDs == ["c"])
        #expect(moved.first { $0.id == Self.uncredited }?.bytes == 100)
        store.moveDownloads(in: index)
        #expect(store.downloads == moved)
        #expect(try makeStore().downloads == moved)
    }

    /// A recording with a track that no download holds must not show as downloaded.
    @Test func aDownloadWaitsUntilDownloadsHoldTheWholeRecording() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let songs = [sonata("a", track: 1, role: "Composer "), sonata("b", track: 2, role: "composer")]
        let store = try makeStore()
        store.download(sonataRecording(Self.uncredited, [songs[0]]), title: "Sonata", client: client)
        await settle(store)
        let index = WorkIndex(songs: songs)
        store.moveDownloads(in: index)
        #expect(store.downloads.map(\.id) == [Self.uncredited])
        store.download(sonataRecording(Self.credited, [songs[1]]), title: "Sonata", client: client)
        await settle(store)
        store.moveDownloads(in: index)
        #expect(store.downloads.map(\.id) == [Self.credited])
        #expect(store.downloads.first?.songIDs == ["a", "b"])
    }

    @Test func aFailedPendingWritePreventsUnrecoverableLoads() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let pending = root.appending(path: "support/pending-downloads.json")
        try FileManager.default.createDirectory(at: pending, withIntermediateDirectories: true)
        let requests = Requests()
        let store = try makeStore(requests)
        store.download(recording("r1", ["a"]), title: "Work", client: client)
        await settle(store)
        #expect(requests.ids.isEmpty)
        #expect(store.failures["r1"] != nil)
        #expect(store.downloads.isEmpty)
    }

    @Test func failedManifestWriteKeepsThePendingDownloadForRestart() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = root.appending(path: "support/downloads.json")
        try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: true)
        let store = try makeStore()
        let work = recording("r1", ["a"])
        store.download(work, title: "Work", client: client)
        await settle(store)
        #expect(store.downloads.isEmpty)
        #expect(store.failures["r1"] != nil)
        #expect(exists("a", in: "support/downloads"))
        try FileManager.default.removeItem(at: manifest)
        let requests = Requests()
        let restarted = try makeStore(requests)
        restarted.resumeDownloads(client: client)
        await settle(restarted)
        #expect(restarted.isDownloaded(work))
        #expect(requests.ids.isEmpty)
    }

    @Test func failedCleanupRetainsPendingUntilFilesAreRemoved() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        try write("a", in: "cache", bytes: 40)
        let pending = root.appending(path: "support/pending-downloads.json")
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { _, _ in throw SubsonicError.http(status: 500) },
            removeDownloadFile: { _ in
                let data = try Data(contentsOf: pending)
                #expect(String(decoding: data, as: UTF8.self).contains("r1"))
                throw CocoaError(.fileWriteNoPermission)
            })
        let work = recording("r1", ["b", "a"])
        store.download(work, title: "Work", client: client)
        await settle(store)
        #expect(exists("a", in: "support/downloads"))
        let restarted = try makeStore()
        #expect(restarted.progress["r1"] == 0)
        restarted.cancelDownload("r1")
        #expect(!exists("a", in: "support/downloads"))
        #expect(try makeStore().progress.isEmpty)
    }

    @Test func downloadListSurvivesARestart() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        func open() -> TrackStore {
            TrackStore(
                cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
                defaults: defaults,
                fetch: { _, _ in
                    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                    try Data(count: 10).write(to: file)
                    return file
                })
        }
        let first = open()
        first.download(recording("r1", ["a"]), title: "Work", client: client)
        await settle(first)
        let second = open()
        #expect(second.downloads.map(\.id) == ["r1"])
        #expect(second.isOffline(song("a")))
    }

    /// A store whose foreground fetch always fails and whose background load writes 10 bytes.
    func makeBackgroundStore(_ defaults: UserDefaults, loads: Requests, hold: Bool = false) -> TrackStore {
        TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults, fetch: { _, _ in throw SubsonicError.http(status: 500) },
            background: { song, _ in
                loads.ids.append(song.id)
                while hold, !Task.isCancelled { try await Task.sleep(for: .milliseconds(10)) }
                let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try Data(count: 10).write(to: file)
                return file
            })
    }

    @Test func downloadLoadsThroughTheBackgroundSession() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let loads = Requests()
        let store = makeBackgroundStore(defaults, loads: loads)
        let recording = recording("r1", ["a", "b"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(loads.ids == ["a", "b"])
        #expect(store.isDownloaded(recording))
        #expect(store.failures.isEmpty)
    }

    @Test func downloadLoadsSeveralTracksAtOnceAfterTheFirst() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let running = Running()
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults, fetch: { _, _ in throw SubsonicError.http(status: 500) },
            background: { _, _ in
                running.count += 1
                running.peak = max(running.peak, running.count)
                try await Task.sleep(for: .milliseconds(100))
                running.count -= 1
                let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try Data(count: 10).write(to: file)
                return file
            })
        let recording = recording("r1", ["a", "b", "c", "d", "e", "f"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(store.isDownloaded(recording))
        #expect(running.peak > 1)
        #expect(running.peak <= DownloadJob.parallelLoads)
    }

    @MainActor final class Running {
        var count = 0
        var peak = 0
    }

    /// Holds the background load of one track until the test opens it.
    @MainActor final class Gate {
        var open = false
    }

    /// Lets a load closure reach the store that it belongs to.
    @MainActor final class StoreBox {
        weak var store: TrackStore?
    }

    /// A store with a background session and a transport that only records which transfers start.
    func makeSharedStore(loads: Requests, transfers: Requests, gate: Gate, held: String) throws -> TrackStore {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        return TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults, transport: { song, _, _ in transfers.ids.append(song.id) },
            background: { song, _ in
                loads.ids.append(song.id)
                while song.id == held, !gate.open, !Task.isCancelled { try await Task.sleep(for: .milliseconds(10)) }
                let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try Data(count: 10).write(to: file)
                return file
            })
    }

    @Test func readAheadWaitsForTheDownloadLoadOfTheSameTrack() async throws {
        let loads = Requests()
        let transfers = Requests()
        let gate = Gate()
        let store = try makeSharedStore(loads: loads, transfers: transfers, gate: gate, held: "b")
        defer { store.clearAll() }
        let recording = recording("r1", ["a", "b", "c"])
        store.download(recording, title: "Work", client: client)
        for _ in 0..<200 where !loads.ids.contains("b") { try await Task.sleep(for: .milliseconds(10)) }
        let reader = Task { try await store.file(for: song("b"), client: client) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(transfers.ids.isEmpty)
        // A transfer from the transport above never ends, so the reader would wait for good.
        guard transfers.ids.isEmpty else { return reader.cancel() }
        gate.open = true
        let file = try await reader.value
        #expect(file.path() == root.appending(path: "support/downloads/b.mp3").path())
        await settle(store)
        #expect(store.isDownloaded(recording))
        #expect(loads.ids.filter { $0 == "b" }.count == 1)
    }

    @Test func aParallelLoadSharesATransferThatOpenedBeforeItStarted() async throws {
        let loads = Requests()
        let transfers = Requests()
        let gate = Gate()
        let box = StoreBox()
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let shared = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults, transport: { song, _, _ in transfers.ids.append(song.id) },
            background: { song, _ in
                loads.ids.append(song.id)
                // Read-ahead asks for "b" after the download window opens and before its parallel loads run.
                if song.id == "a" {
                    let next = self.song("b")
                    let client = self.client
                    Task { @MainActor in box.store?.transfer(for: next, client: client) }
                }
                while song.id == "c", !gate.open, !Task.isCancelled { try await Task.sleep(for: .milliseconds(10)) }
                let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try Data(count: 10).write(to: file)
                return file
            })
        box.store = shared
        defer { shared.clearAll() }
        let recording = recording("r1", ["a", "b", "c"])
        shared.download(recording, title: "Work", client: client)
        for _ in 0..<200 where !loads.ids.contains("c") { try await Task.sleep(for: .milliseconds(10)) }
        #expect(transfers.ids == ["b"])
        #expect(!loads.ids.contains("b"))
        let transfer = try #require(shared.transfers["b"])
        transfer.begin(length: 10, validator: nil)
        transfer.append(Data(count: 10))
        transfer.finish(nil)
        gate.open = true
        await settle(shared)
        #expect(shared.isDownloaded(recording))
        #expect(loads.ids.sorted() == ["a", "c"])
    }

    @Test func failedBackgroundLoadLeavesAFailedStateNotTheDownloadButton() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults, fetch: { _, _ in throw SubsonicError.http(status: 500) },
            background: { _, _ in throw URLError(.networkConnectionLost) })
        let recording = recording("r1", ["a"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(!store.isDownloaded(recording))
        #expect(store.progress["r1"] == nil)
        let state = PageMenu.download(
            of: recording, parts: [], downloads: store.downloads, progress: store.progress, failures: store.failures)
        guard case .failed = state else {
            Issue.record("A failed download shows \(state), not a failed state")
            return
        }
    }

    /// A store whose background load always loses the connection and whose foreground fetch loses it `losses`
    /// times before it delivers 10 bytes.
    func makeLossyStore(_ defaults: UserDefaults, losses: Int, loads: Requests) -> TrackStore {
        var remaining = losses
        return TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { song, _ in
                loads.ids.append(song.id)
                if remaining > 0 {
                    remaining -= 1
                    throw URLError(.networkConnectionLost)
                }
                let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try Data(count: 10).write(to: file)
                return file
            },
            background: { _, _ in throw URLError(.networkConnectionLost) })
    }

    @Test func aLostConnectionIsTriedOnceMoreOnAFreshConnection() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let loads = Requests()
        let store = makeLossyStore(defaults, losses: 1, loads: loads)
        let recording = recording("r1", ["a"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(loads.ids == ["a", "a"])
        #expect(store.isDownloaded(recording))
        #expect(store.failures.isEmpty)
    }

    @Test func aLostConnectionThatStaysLostFailsAfterTheSecondTry() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let loads = Requests()
        let store = makeLossyStore(defaults, losses: 5, loads: loads)
        store.download(recording("r1", ["a"]), title: "Work", client: client)
        await settle(store)
        #expect(loads.ids == ["a", "a"])
        #expect(store.failures["r1"] == "-1005 connection lost")
    }

    @Test func downloadAgainAfterAFailureListsTheDownloadOnce() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let loads = Requests()
        let store = makeLossyStore(defaults, losses: 2, loads: loads)
        let recording = recording("r1", ["a"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(store.downloads.isEmpty)
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(store.downloads.map(\.id) == ["r1"])
        #expect(store.failures.isEmpty)
        let state = PageMenu.download(
            of: recording, parts: [], downloads: store.downloads, progress: store.progress, failures: store.failures)
        guard case .downloaded = state else {
            Issue.record("A finished download shows \(state), not a downloaded state")
            return
        }
    }

    @Test func downloadFallsBackToTheForegroundSessionWhenTheBackgroundSessionFails() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { _, _ in
                let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try Data(count: 10).write(to: file)
                return file
            },
            background: { _, _ in throw URLError(.cannotParseResponse) })
        let recording = recording("r1", ["a"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(store.isDownloaded(recording))
        #expect(store.failures.isEmpty)
    }

    @Test func downloadSkipsTheFailedBackgroundSessionForTheRestOfTheAlbum() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let loads = Requests()
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { _, _ in
                let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try Data(count: 10).write(to: file)
                return file
            },
            background: { song, _ in
                loads.ids.append(song.id)
                throw URLError(.cannotParseResponse)
            })
        let recording = recording("r1", ["a", "b", "c"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(store.isDownloaded(recording))
        #expect(loads.ids == ["a"])
    }

    @Test func aServerAnswerFromTheBackgroundSessionDoesNotFallBack() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let loads = Requests()
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { song, _ in
                loads.ids.append(song.id)
                throw URLError(.timedOut)
            },
            background: { _, _ in throw SubsonicError.http(status: 404) })
        let recording = recording("r1", ["a"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(loads.ids.isEmpty)
        #expect(store.failures["r1"] == "HTTP 404")
    }

    @Test func aCancelFromTheBackgroundSessionDoesNotFallBack() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let loads = Requests()
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { song, _ in
                loads.ids.append(song.id)
                throw URLError(.timedOut)
            },
            background: { _, _ in throw URLError(.cancelled) })
        let recording = recording("r1", ["a"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(loads.ids.isEmpty)
        #expect(store.failures["r1"] == nil)
    }

    @Test func failureTextGivesTheCodeAndAShortName() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults, fetch: { _, _ in throw URLError(.timedOut) },
            background: { _, _ in throw URLError(.networkConnectionLost) })
        let recording = recording("r1", ["a"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(store.failures["r1"] == "-1001 timed out")
    }

    /// A full device is no lost connection: the download fails and does not wait for the network.
    @Test(arguments: [POSIXError(.ENOSPC), URLError(.cannotWriteToFile)] as [any Error])
    func aPlainDownloadOnAFullDeviceSaysNotEnoughSpace(error: any Error) async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults, fetch: { _, _ in throw error }, background: { _, _ in throw error })
        store.download(recording("r1", ["a"]), title: "Work", client: client)
        await settle(store)
        #expect(store.failures["r1"] == "not enough space")
        #expect(store.progress["r1"] == nil)
    }

    @Test func aDownloadThatSharesATransferOnAFullDeviceSaysNotEnoughSpace() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults, fetch: { _, _ in throw URLError(.badURL) },
            transport: { _, _, transfer in
                // This task runs when the download gives up the main actor to wait for the transfer.
                Task { @MainActor in transfer.finish(.storage) }
            })
        defer { store.clearAll() }
        store.download(recording("r1", ["a"]), title: "Work", client: client)
        await settle(store)
        #expect(store.failures["r1"] == "not enough space")
        #expect(store.progress["r1"] == nil)
    }

    @Test func networkReturnResumesADownloadThatLostItsConnection() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let connection = Connection()
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { _, _ in
                guard connection.connected else { throw URLError(.notConnectedToInternet) }
                let file = root.appending(path: "incoming")
                try Data(count: 10).write(to: file)
                return file
            })
        let work = recording("r1", ["a"])
        store.download(work, title: "Work", client: client)
        for _ in 0..<500 where store.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!store.isDownloaded(work))
        #expect(store.progress[work.id] == 0)
        connection.connected = true
        store.networkPathChanged()
        store.resumeDownloads(client: client)
        await settle(store)
        #expect(store.isDownloaded(work))
        #expect(store.failures.isEmpty)
    }

    @Test(arguments: [false, true])
    func networkReturnDuringDownloadCleanupHonoursCancellation(cancelled: Bool) async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let connection = Connection()
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { _, _ in
                if !connection.connected {
                    await withCheckedContinuation { connection.release = $0 }
                    throw URLError(.notConnectedToInternet)
                }
                let file = root.appending(path: "incoming")
                try Data(count: 10).write(to: file)
                return file
            })
        let work = recording("r1", ["a"])
        store.download(work, title: "Work", client: client)
        for _ in 0..<500 where connection.release == nil { try await Task.sleep(for: .milliseconds(10)) }
        let continuation = try #require(connection.release)
        connection.connected = true
        store.networkPathChanged()
        store.resumeDownloads(client: client)
        if cancelled { store.cancelDownload(work.id) }
        continuation.resume()
        await settle(store)
        #expect(store.isDownloaded(work) == !cancelled)
        #expect(store.progress.isEmpty)
    }

    @Test func unfinishedDownloadShowsAsRunningAfterARelaunchAndFinishes() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let first = makeBackgroundStore(defaults, loads: Requests(), hold: true)
        let recording = recording("r1", ["a"])
        first.download(recording, title: "Work", client: client)
        #expect(first.progress["r1"] == 0)
        // The system ends the process while the session keeps the transfer.
        let loads = Requests()
        let second = makeBackgroundStore(defaults, loads: loads)
        #expect(second.progress["r1"] == 0)
        #expect(!second.isDownloaded(recording))
        second.resumeDownloads(client: client)
        await settle(second)
        #expect(second.isDownloaded(recording))
        #expect(second.progress.isEmpty)
        #expect(loads.ids == ["a"])
        first.cancelDownload("r1")
        // A finished download is not asked for again by a third launch.
        let third = makeBackgroundStore(defaults, loads: Requests())
        #expect(third.progress.isEmpty)
    }

    @Test func cancelledDownloadDoesNotComeBackAfterARelaunch() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = makeBackgroundStore(defaults, loads: Requests(), hold: true)
        store.download(recording("r1", ["a"]), title: "Work", client: client)
        store.cancelDownload("r1")
        await settle(store)
        let second = makeBackgroundStore(defaults, loads: Requests())
        #expect(second.progress.isEmpty)
    }

    @Test func cancelBeforeResumeClearsTheRestoredDownload() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let first = makeBackgroundStore(defaults, loads: Requests(), hold: true)
        first.download(recording("r1", ["a"]), title: "Work", client: client)
        let second = makeBackgroundStore(defaults, loads: Requests())
        #expect(second.progress["r1"] == 0)
        second.cancelDownload("r1")
        #expect(second.progress.isEmpty)
        let third = makeBackgroundStore(defaults, loads: Requests())
        #expect(third.progress.isEmpty)
        first.cancelDownload("r1")
    }

    @Test func offlineDownloadKeepsCachedMusicWithoutTheServer() async throws {
        try write("a", in: "cache", bytes: 40)
        let requests = Requests()
        let store = try makeStore(requests)
        defer { store.clearAll() }
        store.networkAllowed = false
        let work = recording("r1", ["a"])
        #expect(store.completeBytes(of: work) == 40)
        store.download(work, title: "Work", client: client)
        await settle(store)
        #expect(store.isDownloaded(work))
        #expect(requests.ids.isEmpty)
    }

    @Test func offlineDownloadKeepsCachedTracksAroundAMissingTrackUntilRecovery() async throws {
        try write("a", in: "cache", bytes: 40)
        try write("c", in: "cache", bytes: 60)
        let requests = Requests()
        let store = try makeStore(requests)
        defer { store.clearAll() }
        let work = recording("r1", ["a", "b", "c"])
        store.networkAllowed = false
        store.download(work, title: "Work", client: client)
        await settle(store)
        #expect(requests.ids.isEmpty)
        #expect(store.downloadBytes == 100)
        #expect(!store.isDownloaded(work))
        #expect(store.progress["r1"] != nil)
        store.clearCache()
        #expect(store.offline == ["a", "c"])
        store.networkAllowed = true
        store.resumeDownloads(client: client)
        await settle(store)
        #expect(requests.ids == ["b"])
        #expect(store.isDownloaded(work))
        #expect(store.downloads.first?.bytes == 200)
    }

    @Test func cancellingAWaitingDownloadReleasesItsCopiedTracks() async throws {
        try write("a", in: "cache", bytes: 40)
        let store = try makeStore()
        defer { store.clearAll() }
        store.networkAllowed = false
        store.download(recording("r1", ["a", "b"]), title: "Work", client: client)
        await settle(store)
        #expect(store.downloadBytes == 40)
        store.cancelDownload("r1")
        #expect(store.downloadBytes == 0)
        #expect(store.progress.isEmpty)
        #expect(store.failures.isEmpty)
        #expect(store.isOffline(song("a")))
    }

    @Test func downloadCopiesCachedTracksInsteadOfFetchingThemAgain() async throws {
        try write("a", in: "cache", bytes: 40)
        let requests = Requests()
        let store = try makeStore(requests)
        store.download(recording("r1", ["a", "b"]), title: "Work", client: client)
        await settle(store)
        #expect(requests.ids == ["b"])
        #expect(exists("a", in: "cache"))
        #expect(exists("a", in: "support/downloads"))
        #expect(store.downloads.first?.bytes == 140)
    }

    @Test func downloadAfterRemovingADownloadStillUsesTheCache() async throws {
        try write("a", in: "cache", bytes: 40)
        let requests = Requests()
        let store = try makeStore(requests)
        let work = recording("r1", ["a"])
        store.download(work, title: "Work", client: client)
        await settle(store)
        let stored = try #require(store.downloads.first)
        store.remove(stored)
        #expect(exists("a", in: "cache"))
        store.download(work, title: "Work", client: client)
        await settle(store)
        #expect(requests.ids.isEmpty)
        #expect(exists("a", in: "support/downloads"))
        #expect(store.downloads.count == 1)
    }

    @Test func failedDownloadKeepsNoPartOfTheRecording() async throws {
        let requests = Requests()
        requests.failing = ["c"]
        let store = try makeStore(requests)
        let recording = recording("r1", ["a", "b", "c"])
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(store.downloads.isEmpty)
        #expect(store.offline.isEmpty)
        #expect(store.failures["r1"] != nil)
        #expect(!exists("a", in: "support/downloads"))
    }

    @Test func failedDownloadKeepsATrackThatAnotherDownloadHolds() async throws {
        let requests = Requests()
        requests.failing = ["b"]
        let store = try makeStore(requests)
        store.download(recording("owner", ["a"]), title: "Other work", client: client)
        await settle(store)
        store.download(recording("r1", ["a", "b"]), title: "Work", client: client)
        await settle(store)
        #expect(exists("a", in: "support/downloads"))
        #expect(store.downloads.map(\.id) == ["owner"])
        #expect(store.failures["r1"] != nil)
    }

    @Test func recordingDownloadsOnlyOnce() async throws {
        let requests = Requests()
        let store = try makeStore(requests)
        let recording = recording("r1", ["a"])
        store.download(recording, title: "Work", client: client)
        store.download(recording, title: "Work", client: client)
        await settle(store)
        store.download(recording, title: "Work", client: client)
        await settle(store)
        #expect(requests.ids == ["a"])
        #expect(store.downloads.count == 1)
    }

    @Test func removeKeepsATrackThatAnotherDownloadHolds() async throws {
        let store = try makeStore()
        store.download(recording("r1", ["a", "b"]), title: "One", client: client)
        await settle(store)
        store.download(recording("r2", ["b", "c"]), title: "Two", client: client)
        await settle(store)
        let one = try #require(store.downloads.first { $0.id == "r1" })
        store.remove(one)
        #expect(!exists("a", in: "support/downloads"))
        #expect(exists("b", in: "support/downloads"))
        #expect(store.offline == ["b", "c"])
        #expect(store.downloads.map(\.id) == ["r2"])
    }

    @Test func cancelStopsADownloadAndKeepsNothing() async throws {
        let store = try makeStore()
        store.download(recording("r1", ["a", "b", "c"]), title: "Work", client: client)
        store.cancelDownload("r1")
        await settle(store)
        #expect(store.downloads.isEmpty)
        #expect(store.offline.isEmpty)
        #expect(store.failures.isEmpty)
    }

    /// A store whose first track loads at once and whose later tracks load until cancelled, then still finish.
    /// A load that ends late is the worst case: it must not publish its file.
    func makeSlowAheadStore(_ started: Requests) throws -> TrackStore {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        return TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { song, _ in
                started.ids.append(song.id)
                if song.id != "a" {
                    for _ in 0..<30 where !Task.isCancelled { try await Task.sleep(for: .milliseconds(10)) }
                }
                let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try Data(count: 10).write(to: file)
                return file
            })
    }

    func waitForLoads(_ started: Requests, count: Int) async throws {
        for _ in 0..<500 where started.ids.count < count { try await Task.sleep(for: .milliseconds(10)) }
        #expect(started.ids.count >= count)
    }

    @Test func cancelWhileLaterTracksLoadStopsEveryLoadAndKeepsNothing() async throws {
        let started = Requests()
        let store = try makeSlowAheadStore(started)
        store.download(recording("r1", ["a", "b", "c", "d"]), title: "Work", client: client)
        try await waitForLoads(started, count: 3)
        store.cancelDownload("r1")
        await settle(store)
        try await Task.sleep(for: .milliseconds(400))
        for id in ["a", "b", "c", "d"] { #expect(!exists(id, in: "support/downloads")) }
        #expect(store.downloads.isEmpty)
        #expect(store.offline.isEmpty)
        #expect(store.failures.isEmpty)
        #expect(store.downloadBytes == 0)
    }

    @Test func clearAllDuringAParallelDownloadLeavesNoFileInDownloads() async throws {
        let started = Requests()
        let store = try makeSlowAheadStore(started)
        store.download(recording("r1", ["a", "b", "c", "d"]), title: "Work", client: client)
        try await waitForLoads(started, count: 3)
        store.clearAll()
        try await Task.sleep(for: .milliseconds(500))
        for id in ["a", "b", "c", "d"] { #expect(!exists(id, in: "support/downloads")) }
        #expect(store.offline.isEmpty)
        #expect(store.downloadBytes == 0)
        #expect(store.downloads.isEmpty)
    }

    @Test func aFailedTrackStopsTheOtherLoadsAndShowsItsError() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let started = Requests()
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { song, _ in
                started.ids.append(song.id)
                if song.id == "d" { throw SubsonicError.http(status: 500) }
                if song.id != "a" {
                    for _ in 0..<30 where !Task.isCancelled { try await Task.sleep(for: .milliseconds(10)) }
                }
                let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try Data(count: 10).write(to: file)
                return file
            })
        store.download(recording("r1", ["a", "b", "c", "d"]), title: "Work", client: client)
        await settle(store)
        try await Task.sleep(for: .milliseconds(400))
        for id in ["a", "b", "c", "d"] { #expect(!exists(id, in: "support/downloads")) }
        #expect(store.failures["r1"] != nil)
        #expect(store.downloads.isEmpty)
    }

    @Test func cancelOfARunningForegroundLoadIsNotAFailure() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let requests = Requests()
        // URLSession ends a cancelled wait with URLError.cancelled, whatever the task state.
        let store = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { song, _ in
                requests.ids.append(song.id)
                while !Task.isCancelled { try await Task.sleep(for: .milliseconds(10)) }
                throw URLError(.cancelled)
            })
        store.download(recording("r1", ["a"]), title: "Work", client: client)
        for _ in 0..<500 where requests.ids.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(requests.ids == ["a"])
        store.cancelDownload("r1")
        await settle(store)
        #expect(store.failures.isEmpty)
        #expect(store.downloads.isEmpty)
    }

    @Test func cancelShowsAtOnceAndADownloadCanStartAgain() async throws {
        let store = try makeStore()
        let recording = recording("r1", ["a", "b"])
        store.download(recording, title: "Work", client: client)
        store.cancelDownload("r1")
        #expect(store.progress["r1"] == nil)
        store.download(recording, title: "Work", client: client)
        #expect(store.progress["r1"] == 0)
        await settle(store)
        #expect(store.downloads.map(\.id) == ["r1"])
        #expect(store.failures.isEmpty)
    }

    @Test func cancelOfAWaitingRestartKeepsNothing() async throws {
        let store = try makeStore()
        let recording = recording("r1", ["a"])
        store.download(recording, title: "Work", client: client)
        store.cancelDownload("r1")
        store.download(recording, title: "Work", client: client)
        store.cancelDownload("r1")
        await settle(store)
        #expect(store.downloads.isEmpty)
        #expect(store.offline.isEmpty)
    }

    @Test func recordingIsOfflineOnlyWithEveryTrack() throws {
        try write("a", in: "cache", bytes: 10)
        let store = try makeStore()
        #expect(store.isOffline(recording("r1", ["a"])))
        #expect(!store.isOffline(recording("r1", ["a", "b"])))
        #expect(!store.isOffline(recording("r1", [])))
    }
}
