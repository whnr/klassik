import Foundation
import Testing

@testable import Klassik

@MainActor
struct CachedLibraryRestartTests {
    @Test func theSavedLibraryPlaysBeforeTheServerAnswers() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let store = CredentialStore(defaults: defaults)
        defer {
            store.clear()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let login = ServerCredentials(
            url: try #require(URL(string: "https://\(HeldServer.host)")), username: "listener-\(suite)",
            password: "fixture")
        try store.save(login)
        // The listener set the filter before the restart, so the start goes through to the end.
        defaults.set(true, forKey: Setting.classicalFilterSet.key(of: login))
        let cache = root.appending(path: "library.json")
        let artFolder = root.appending(path: "art")
        let linksFolder = root.appending(path: "covers")
        let downloads = root.appending(path: "downloads")
        var song = WorkIndexTests.song("movement", album: "disc", track: 1, work: "Sonata")
        song.genre = "Classical"
        song.coverArt = "cover"
        song.suffix = "mp3"
        try LibraryCache(server: login.url, username: login.username, syncedAt: .now, songs: [song], marker: "1|-")
            .write(to: cache)

        let art = ImageStore(folder: artFolder)
        let png = try CoverArtTests.png()
        let hash = try #require(await art.store(content: png))
        var links = CoverLinks()
        links.discs[CoverPlan.key(of: song)] = .init(hash: hash, source: "cover")
        try FileManager.default.createDirectory(at: linksFolder, withIntermediateDirectories: true)
        let linksURL = linksFolder.appending(path: ImageStore.name(CoverArt.account(login)) + ".json")
        try JSONEncoder().encode(links).write(to: linksURL, options: .atomic)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let downloaded = downloads.appending(path: "movement.mp3")
        try FileManager.default.copyItem(at: FormatFixtures.url("mp3-1", "mp3"), to: downloaded)

        let noFacts: Web.Fetch = { _ in .init(data: Data(), status: 404) }
        let reopenedArt = ImageStore(folder: artFolder)
        await reopenedArt.loaded()
        let tracks = TrackStore(
            cacheFolder: root.appending(path: "tracks"), downloadFolder: downloads, defaults: defaults)
        HeldServer.serve([song])
        URLProtocol.registerClass(HeldServer.self)
        defer {
            for endpoint in ["ping", "getIndexes"] { HeldServer.release(endpoint) }
            URLProtocol.unregisterClass(HeldServer.self)
        }
        let model = AppModel(
            store: store, library: Library(cacheURL: cache, defaults: defaults),
            listener: ListenerData(folder: root.appending(path: "listeners")), defaults: defaults, trackStore: tracks,
            albumCovers: AlbumCovers(
                store: reopenedArt, folder: linksFolder, fetch: { _ in throw URLError(.notConnectedToInternet) }),
            enrichment: Enrichment(
                musicBrainz: MusicBrainz(fetch: noFacts, pacer: Pacer(interval: 0)),
                wikidata: Wikidata(fetch: noFacts, pacer: Pacer(interval: 0)),
                cacheURL: root.appending(path: "enrichment.json")),
            people: PersonFactsStore(
                service: PersonFactsService(fetch: noFacts, pacer: WikimediaPacer(interval: .zero)),
                cacheURL: root.appending(path: "people.json")))
        defer { model.sweep.stop() }

        /// What the listener can open and play while the server is silent.
        func expectTheSavedLibrary() async {
            #expect(model.library.songs.map(\.id) == ["movement"])
            if let recording = model.library.index.composers.first?.works.first?.recordings.first {
                #expect(recording.songs.map(\.id) == ["movement"])
                #expect(OnThisIPhone(index: model.library.index, tracks: tracks.offline).isWhole(recording))
                #expect(tracks.isOffline(recording))
            } else {
                Issue.record("The saved recording is missing")
            }
            #expect(model.albumCovers.candidates(for: song) == [hash])
            #expect(await reopenedArt.data(named: hash) == png)
            #expect(tracks.completeFile(song.playbackTrack) == downloaded)
        }

        let restart = Task { await model.start() }
        // A start that asks the server before it loads the library stands at a held answer with an empty library.
        try await wait { HeldServer.isAsked("ping") }
        #expect(HeldServer.isAsked("ping"))
        #expect(model.isChecking)
        await expectTheSavedLibrary()

        HeldServer.release("ping")
        try await wait { HeldServer.isAsked("getIndexes") }
        #expect(HeldServer.isAsked("getIndexes"))
        #expect(model.library.checkedAt == nil)
        await expectTheSavedLibrary()

        HeldServer.release("getIndexes")
        await restart.value
        // The first network path of the launch can run the check in place of the start.
        try await wait { model.library.checkedAt != nil }
        #expect(model.library.checkedAt != nil)
        #expect(model.serverReached == true)
        await expectTheSavedLibrary()
    }

    /// Ends after five seconds at most, before the app gives up a silent request.
    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }
}

/// Holds its answers to the ping and to the change marker until the test has looked at the device state.
private final class HeldServer: URLProtocol {
    static let host = "restart-\(UUID().uuidString.lowercased()).test"
    // URLSession and the test share the held requests and the songs under this lock.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var held: [String: [HeldServer]] = ["ping": [], "getIndexes": []]
    nonisolated(unsafe) private static var songs: [Song] = []

    static func serve(_ songs: [Song]) {
        lock.withLock { self.songs = songs }
    }

    static func isAsked(_ endpoint: String) -> Bool {
        lock.withLock { held[endpoint]?.isEmpty == false }
    }

    /// Answers the held requests, and from now on each new one at once.
    static func release(_ endpoint: String) {
        let waiting = lock.withLock { held.removeValue(forKey: endpoint) ?? [] }
        for request in waiting { request.answer() }
    }

    /// Returns false when the request needs no hold.
    private static func hold(_ request: HeldServer, for endpoint: String) -> Bool {
        lock.withLock {
            guard held[endpoint] != nil else { return false }
            held[endpoint]?.append(request)
            return true
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if !Self.hold(self, for: request.url?.lastPathComponent ?? "") { answer() }
    }

    private func answer() {
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body(of: url.lastPathComponent).utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of endpoint: String) -> String {
        let result =
            switch endpoint {
            case "getIndexes": #","indexes":{"lastModified":1}"#
            case "getScanStatus": #","scanStatus":{"scanning":false}"#
            case "search3": #","searchResult3":{"song":\#(savedSongs())}"#
            default: ""
            }
        return #"{"subsonic-response":{"status":"ok","version":"1.16.1"\#(result)}}"#
    }

    /// The songs of a test always encode, so the empty list never shows.
    private static func savedSongs() -> String {
        let saved = lock.withLock { songs }
        return (try? JSONEncoder().encode(saved)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    override func stopLoading() {}
}
