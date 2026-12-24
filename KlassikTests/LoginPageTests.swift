import Foundation
import Network
import Testing

@testable import Klassik
@testable import KlassikEngine

/// A Wi-Fi login page answers a track request with status 200 and HTML. No path may keep it as audio, and each one
/// treats it as no answer of the server. `BackgroundDownloadsTests` covers the session of the system.
@Suite(.serialized)
@MainActor
struct LoginPageTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "login-\(UUID().uuidString)")
    let song = Song(id: "a", title: "Track a", duration: 10, suffix: "flac")

    func makeStore(background: TrackStore.BackgroundLoad? = nil) throws -> TrackStore {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        return TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults, background: background)
    }

    /// The track files on the device, whole or partial.
    func files() -> [String] {
        ["cache", "support/downloads"].flatMap {
            (try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: $0).path())) ?? []
        }
    }

    /// The types of audio and of Subsonic errors pass, and so does an answer without a type.
    @Test(
        arguments: [
            ("text/html", true), ("Text/HTML; charset=utf-8", true), ("application/xhtml+xml", true),
            ("audio/flac", false), ("audio/mpeg", false), ("application/octet-stream", false), ("video/mp4", false),
            ("text/plain", false), ("application/json", false), ("text/xml", false), ("application/xml", false),
            (nil, false),
        ] as [(String?, Bool)])
    func onlyAWebPageIsNoAudio(type: String?, isWebPage: Bool) throws {
        let url = try #require(URL(string: "https://music.example.org/rest/stream"))
        let response = try #require(
            HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: type.map { ["Content-Type": $0] }))
        #expect(response.isWebPage == isWebPage)
        #expect(SubsonicError.refusal(of: response) == (isWebPage ? .notSubsonic : nil))
    }

    @Test func aStreamEndsAsALostConnection() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let server = try await PageServer(type: "text/html; charset=utf-8")
        defer { server.stop() }
        let store = try makeStore()
        guard case .stream(let transfer) = try await store.source(for: song, client: server.client) else {
            Issue.record("A FLAC track must stream")
            return
        }
        await #expect(throws: TrackTransfer.Failure.truncated) { try await transfer.finished() }
        #expect(files().isEmpty)
    }

    /// The same body under another type still arrives: only the type of a web page ends a request.
    @Test func aStreamTakesOtherTypes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let server = try await PageServer(type: "application/octet-stream")
        defer { server.stop() }
        let store = try makeStore()
        let file = try await store.file(for: song, client: server.client)
        #expect(try Data(contentsOf: file) == PageServer.page)
    }

    @Test func playbackPausesQuietly() async throws {
        let server = try await PageServer(type: "text/html")
        let store = try makeStore()
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let player = PlaybackSession(engine: GaplessEngine(), store: store, defaults: defaults)
        player.server = server.client
        defer {
            player.stop()
            store.clearAll()
            server.stop()
            try? FileManager.default.removeItem(at: root)
        }
        let recording = WorkIndex.Recording(id: "recording", album: "Fixture", songs: [song])
        let work = WorkIndex.Work(
            id: "work", title: "Fixture", composer: "Fixture", isTagged: false, recordings: [recording])
        player.play(QueueItem(work: work, recording: recording))
        for _ in 0..<200 where player.connection.playbackTrouble == nil && player.error == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(player.isPaused)
        #expect(player.error == nil)
        #expect(player.connection.playbackTrouble == .unreachable)
    }

    /// The download waits for the server, as it does without a network. With `ownLoad`, the system session fails
    /// first and the app's own session loads the track; without it, the download shares the transfer of playback.
    @Test(arguments: [false, true])
    func aDownloadWaitsAndStoresNothing(ownLoad: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let server = try await PageServer(type: "text/html")
        defer { server.stop() }
        let failing: TrackStore.BackgroundLoad = { _, _ in throw URLError(.cannotParseResponse) }
        let store = try makeStore(background: ownLoad ? failing : nil)
        let recording = WorkIndex.Recording(id: "r1", album: "Album", songs: [song])
        store.download(recording, title: "Work", client: server.client)
        for _ in 0..<500 where store.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!store.isRunning)
        #expect(!store.isDownloaded(recording))
        #expect(!store.isOffline(recording))
        #expect(store.progress["r1"] == 0)
        #expect(files().isEmpty)
    }

    /// A page that answers one range leaves ranges on, as a lost connection does; the next read asks again.
    @Test func aRangeAsksAgainAfterAPage() async throws {
        let data = TrackTransferTests.resource
        let server = TrackTransferTests.RangeServer(data: data)
        let load = server.loader
        let answered = CancelFlag()
        let transfer = TrackTransfer(
            songID: "ranged", partial: root.appending(path: "ranged.partial"),
            target: root.appending(path: "ranged.mp3"), url: URL(string: "https://fixture.invalid/stream"),
            rangeLoader: { request, receiver in
                if answered.isSet { return load(request, receiver) }
                answered.set()
                // The transfer holds its lock during this call, and the answer needs that lock.
                DispatchQueue.global(qos: .userInitiated).async {
                    let page = request.url.flatMap {
                        HTTPURLResponse(
                            url: $0, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"])
                    }
                    if let page { _ = receiver.head(page) }
                    receiver.end(failed: true)
                }
                return {}
            })
        transfer.begin(length: Int64(data.count), validator: server.validator)
        defer {
            transfer.cancel()
            try? FileManager.default.removeItem(at: root)
        }
        let bytes = try await TrackTransferTests.readOnWorker(transfer, at: 2_000_000, count: 16)
        #expect(bytes == Array(data[2_000_000..<2_000_016]))
    }
}

/// Answers every request on this device with one page and status 200, as a Wi-Fi login page does.
private final class PageServer: Sendable {
    static let page = Data("<!DOCTYPE html><html><body>Sign in to Wi-Fi</body></html>".utf8)

    let client: SubsonicClient
    private let listener: NWListener

    init(type: String) async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let queue = DispatchQueue(label: "fixture.page")
        let head =
            "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(Self.page.count)\r\n"
            + "Connection: close\r\n\r\n"
        let answer = Data(head.utf8) + Self.page
        let (states, continuation) = AsyncStream.makeStream(of: NWListener.State.self)
        listener.stateUpdateHandler = { continuation.yield($0) }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                connection.send(
                    content: answer, contentContext: .finalMessage, isComplete: true,
                    completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
        for await state in states {
            if case .failed(let error) = state { throw error }
            if case .ready = state { break }
        }
        let port = try #require(listener.port?.rawValue)
        let url = try #require(URL(string: "http://127.0.0.1:\(port)"))
        client = SubsonicClient(credentials: ServerCredentials(url: url, username: "joe", password: "x"))
        self.listener = listener
    }

    func stop() { listener.cancel() }
}
