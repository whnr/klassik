import Foundation
import Testing

@testable import Klassik

@MainActor
struct CachedLibraryRestartTests {
    @Test func theSavedLibraryPlaysBeforeTheServerAnswers() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let login = ServerCredentials(
            url: try #require(URL(string: "https://restart.test")), username: "listener", password: "fixture")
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

        let library = Library(cacheURL: cache, defaults: defaults)
        let reopenedArt = ImageStore(folder: artFolder)
        await reopenedArt.loaded()
        let covers = AlbumCovers(store: reopenedArt, folder: linksFolder)
        covers.networkAllowed = false
        covers.attach(login)
        library.classicalChanged = {
            covers.plan(classical: library.classical, library: library.songs)
        }
        defer { library.classicalChanged = nil }
        let tracks = TrackStore(
            cacheFolder: root.appending(path: "tracks"), downloadFolder: downloads, defaults: defaults)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldLibraryAnswer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = SubsonicClient(credentials: login, session: session)

        let restart = Task {
            await library.load(for: login)
            await library.syncIfChanged(with: client)
            HeldLibraryAnswer.requests.continuation.finish()
        }
        defer { HeldLibraryAnswer.release() }
        var responses = HeldLibraryAnswer.requests.stream.makeAsyncIterator()
        let waiting = await responses.next()
        #expect(waiting == true)

        #expect(library.isChecking)
        #expect(library.songs.map(\.id) == ["movement"])
        if let recording = library.index.composers.first?.works.first?.recordings.first {
            #expect(recording.songs.map(\.id) == ["movement"])
            #expect(OnThisIPhone(index: library.index, tracks: tracks.offline).isWhole(recording))
            #expect(tracks.isOffline(recording))
        } else {
            Issue.record("The saved recording is missing")
        }
        #expect(covers.candidates(for: song) == [hash])
        #expect(await reopenedArt.data(named: hash) == png)
        #expect(tracks.completeFile(song.playbackTrack) == downloaded)

        HeldLibraryAnswer.release()
        await restart.value
        #expect(library.checkedAt != nil)
        #expect(library.songs.map(\.id) == ["movement"])
    }
}

/// Holds the first marker response until the test has inspected the device state.
private final class HeldLibraryAnswer: URLProtocol {
    static let requests = AsyncStream<Bool>.makeStream()
    // URLSession and the test exchange the pending request under this lock.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var pending: HeldLibraryAnswer?

    static func release() {
        let answer = lock.withLock {
            let answer = pending
            pending = nil
            return answer
        }
        answer?.respond(#""indexes":{"lastModified":1}"#)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if request.url?.lastPathComponent == "getIndexes" {
            Self.lock.withLock { Self.pending = self }
            Self.requests.continuation.yield(true)
        } else {
            respond(#""scanStatus":{"scanning":false}"#)
        }
    }

    private func respond(_ body: String) {
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { return }
        let json = #"{"subsonic-response":{"status":"ok","version":"1.16.1",\#(body)}}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
