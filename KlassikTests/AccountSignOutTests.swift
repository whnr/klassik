import Foundation
import Testing

@testable import Klassik

@MainActor
struct AccountSignOutTests {
    @Test func signOutRemovesMusicButKeepsEachListenersData() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        let store = CredentialStore(defaults: defaults)
        defer {
            store.clear()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let url = try #require(URL(string: "https://\(SignOutServer.host)"))
        let first = ServerCredentials(url: url, username: "first-\(suite)", password: "fixture")
        let second = ServerCredentials(url: url, username: "second-\(suite)", password: "fixture")
        let listeners = root.appending(path: "listeners")
        let firstFile = DeviceStore(server: url, username: first.username, folder: listeners)
        let secondFile = DeviceStore(server: url, username: second.username, folder: listeners)
        let firstData = try data("first", starred: true)
        let secondData = try data("second", starred: false)
        try firstFile.save(firstData)
        try secondFile.save(secondData)
        try store.save(first)
        defaults.set(true, forKey: Setting.staysOffline.rawValue)
        for login in [first, second] {
            defaults.set(true, forKey: Setting.classicalFilterSet.key(of: login))
        }

        let cache = root.appending(path: "library.json")
        let song = Song(
            id: "shared-track", title: "Movement", albumId: "disc", suffix: "mp3", genre: "Classical",
            works: [Song.Work(name: "Sonata")], starred: "2026-01-01T00:00:00Z")
        try LibraryCache(server: url, username: first.username, syncedAt: .now, songs: [song]).write(to: cache)
        let downloadFolder = root.appending(path: "downloads")
        let musicCache = root.appending(path: "music")
        for folder in [downloadFolder, musicCache] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let downloaded = downloadFolder.appending(path: "shared-track.mp3")
        let cached = musicCache.appending(path: "cached-track.mp3")
        let manifest = root.appending(path: "downloads.json")
        try Data(count: 16).write(to: downloaded)
        try Data(count: 16).write(to: cached)
        let download = TrackStore.Download(
            id: "recording", title: "Sonata", detail: "Disc", songIDs: [song.id], bytes: 16, date: .now)
        try JSONEncoder().encode([download]).write(to: manifest, options: .atomic)
        let tracks = TrackStore(cacheFolder: musicCache, downloadFolder: downloadFolder, defaults: defaults)
        let listener = ListenerData(folder: listeners)
        // A lookup never leaves the device, also when a sign-in ends Stay Offline.
        let noFacts: Web.Fetch = { _ in .init(data: Data(), status: 404) }
        let model = AppModel(
            store: store, library: Library(cacheURL: cache, defaults: defaults), listener: listener,
            defaults: defaults, trackStore: tracks,
            enrichment: Enrichment(
                musicBrainz: MusicBrainz(fetch: noFacts, pacer: Pacer(interval: 0)),
                wikidata: Wikidata(fetch: noFacts, pacer: Pacer(interval: 0)),
                cacheURL: root.appending(path: "enrichment.json")),
            people: PersonFactsStore(
                service: PersonFactsService(fetch: noFacts, pacer: WikimediaPacer(interval: .zero)),
                cacheURL: root.appending(path: "people.json")))
        defer { model.sweep.stop() }
        await model.start()
        #expect(!model.canDeleteDataFromWelcome)

        let pictureKey = "portrait-\(suite)"
        let coverKey = CoverArt.storeKey(album: "disc", credentials: first)
        let png = try CoverArtTests.png()
        await model.pictures.loaded()
        await model.albumArt.loaded()
        defer { model.pictures.remove(named: ImageStore.name(pictureKey)) }
        try #require(await model.pictures.store(png, for: pictureKey))
        try #require(await model.albumArt.store(png, for: coverKey))
        #expect(tracks.downloads == [download])
        #expect(tracks.offline == ["shared-track", "cached-track"])
        #expect(model.library.starredSongs == [song.id])
        #expect(model.notes.notes(at: NotePlace(recording: "recording", movement: 0)) == firstData.notes["recording"])
        #expect(model.recordingOrder.pendingChanges == firstData.pendingFavourites)

        model.signOut()
        await model.library.cacheWrite?.value
        await model.albumArt.loaded()

        #expect(model.credentials == nil)
        #expect(model.canDeleteDataFromWelcome)
        #expect(store.load() == nil)
        #expect(model.library.songs.isEmpty)
        #expect(model.library.starredSongs.isEmpty)
        #expect(model.library.index.albums.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: cache.path))
        #expect(tracks.downloads.isEmpty)
        #expect(tracks.offline.isEmpty)
        for file in [downloaded, cached, manifest] {
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
        #expect(await model.albumArt.data(for: coverKey) == nil)
        #expect(await model.pictures.data(for: pictureKey) == png)
        #expect(listener.file.data == DeviceStore.Data())
        #expect(model.recordingOrder.pendingChanges.isEmpty)
        #expect(try firstFile.load() == firstData)
        #expect(try secondFile.load() == secondData)

        URLProtocol.registerClass(SignOutServer.self)
        defer { URLProtocol.unregisterClass(SignOutServer.self) }
        try #require(await model.signIn(second) == nil)
        #expect(!model.staysOffline)
        model.staysOffline = true
        #expect(model.credentials == second)
        #expect(model.onboarding == .filter)
        #expect(listener.file.data == secondData)
        #expect(model.notes.notes(at: NotePlace(recording: "recording", movement: 0)) == secondData.notes["recording"])
        #expect(model.recordingOrder.pendingChanges == secondData.pendingFavourites)
        #expect(!model.recordingOrder.isFavourite(album: "disc"))
        model.signOut()
        await model.library.cacheWrite?.value
        await model.albumArt.loaded()

        try #require(await model.signIn(first) == nil)
        #expect(!model.staysOffline)
        model.staysOffline = true
        #expect(model.credentials == first)
        #expect(model.onboarding == .filter)
        #expect(listener.file.data == firstData)
        #expect(model.notes.notes(at: NotePlace(recording: "recording", movement: 0)) == firstData.notes["recording"])
        #expect(model.recordingOrder.pendingChanges == firstData.pendingFavourites)
        #expect(model.recordingOrder.isFavourite(album: "disc"))
        #expect(tracks.offline.isEmpty)
        #expect(try secondFile.load() == secondData)
        #expect(await model.pictures.data(for: pictureKey) == png)
    }

    private func data(_ text: String, starred: Bool) throws -> DeviceStore.Data {
        var data = DeviceStore.Data(
            favouriteWorks: starred ? ["work"] : [],
            favouriteAlbums: starred ? ["disc"] : [],
            notes: ["recording": [ListeningNote(movement: 0, at: 5, text: text)]])
        data.queue(try #require(DeviceStore.FavouriteChange(target: .album("disc"), isSet: starred)))
        data.queue(try #require(DeviceStore.FavouriteChange(target: .songs(["shared-track"]), isSet: starred)))
        data.unplaced = [
            Backup.Recording(
                key: "missing", album: "Another disc",
                movements: [.init(position: 1, title: "Movement", notes: [.init(at: 12, text: text)])])
        ]
        return data
    }
}

/// Only the ping gets an answer. The listener files must open without a library sync.
private final class SignOutServer: URLProtocol {
    static let host = "signout-\(UUID().uuidString.lowercased()).test"

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.lastPathComponent == "ping",
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
