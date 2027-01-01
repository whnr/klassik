import Foundation
import Testing

@testable import Klassik

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@MainActor
struct OfflineConnectionTests {
    private func client(_ connection: ServerConnection, host: String) -> SubsonicClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OfflineProbeProtocol.self]
        return SubsonicClient(
            credentials: ServerCredentials(url: URL(string: "https://\(host)")!, username: "joe", password: "x"),
            session: URLSession(configuration: configuration), connection: connection)
    }

    /// Its own settings, so that Stay Offline of one test never reaches another.
    private func connection() throws -> ServerConnection {
        ServerConnection(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
    }

    @Test func stayOfflineBlocksExistingClientsUntilTheChoiceEnds() async throws {
        let connection = try self.connection()
        let host = "\(UUID().uuidString).test"
        let client = client(connection, host: host)
        connection.staysOffline = true
        await #expect(throws: URLError.self) { try await client.get("ping") }
        #expect(OfflineProbeProtocol.count(host) == 0)
        connection.staysOffline = false
        _ = try await client.get("ping")
        #expect(OfflineProbeProtocol.count(host) == 1)
        #expect(connection.trouble == nil)
    }

    @Test func aPullMakesOneAttemptAndKeepsTheOfflineChoice() async throws {
        let connection = try self.connection()
        connection.staysOffline = true
        let host = "timeout-\(UUID().uuidString).test"
        let client = client(connection, host: host)
        await #expect(throws: URLError.self) { try await client.probe() }
        #expect(OfflineProbeProtocol.count(host) == 1)
        #expect(connection.staysOffline)
        #expect(connection.trouble == .unreachable)
    }

    @Test func theLineGoesWhenTheServerAnswers() async throws {
        let connection = try self.connection()
        await #expect(throws: URLError.self) {
            try await client(connection, host: "timeout-\(UUID().uuidString).test").probe()
        }
        #expect(connection.immediateOffline.isOffline)
        try await client(connection, host: "\(UUID().uuidString).test").probe()
        #expect(connection.immediateOffline == .online)
    }

    @Test func aLoginPageIsNotAServerAnswer() async throws {
        let connection = try self.connection()
        await #expect(throws: SubsonicError.notSubsonic) {
            try await client(connection, host: "login-\(UUID().uuidString).test").probe()
        }
        #expect(connection.trouble == .unreachable)
    }

    @Test(arguments: ["slow-", "lost-"])
    func aRecoveredReadNeverMakesTheAppOffline(prefix: String) async throws {
        let connection = try self.connection()
        let host = "\(prefix)\(UUID().uuidString).test"
        var reconnects = 0
        connection.onAnswer = { reconnects += 1 }

        _ = try await client(connection, host: host).ping()

        #expect(OfflineProbeProtocol.count(host) == 2)
        #expect(connection.immediateOffline == .online)
        #expect(reconnects == 0)
    }

    @Test func aSlowScanStatusNeverMakesTheAppOffline() async throws {
        let connection = try self.connection()
        let host = "scan-\(UUID().uuidString).test"
        var reconnects = 0
        connection.onAnswer = { reconnects += 1 }

        let marker = try await client(connection, host: host).changeMarker()

        #expect(marker == "1|2026-10-18T01:29:20Z")
        #expect(OfflineProbeProtocol.count(host) == 3)
        #expect(connection.immediateOffline == .online)
        #expect(reconnects == 0)
    }

    @Test func stayOfflineBetweenTheTriesStopsTheSecondTry() async throws {
        let connection = try self.connection()
        let host = "slow-\(UUID().uuidString).test"
        OfflineProbeProtocol.duringFirstTry(host) { connection.staysOffline = true }

        let error = await #expect(throws: URLError.self) { try await client(connection, host: host).ping() }

        // Diagnostics shows the text of this error as the last error.
        #expect(error?.code == .notConnectedToInternet)
        #expect(OfflineProbeProtocol.count(host) == 1)
        #expect(connection.trouble == nil)
        connection.staysOffline = false
        #expect(connection.immediateOffline == .online)
    }

    @Test(arguments: [("timeout-", 2), ("refused-", 1), ("no-network-", 1)])
    func aFailedReadReportsTheOutage(prefix: String, attempts: Int) async throws {
        let connection = try self.connection()
        let host = "\(prefix)\(UUID().uuidString).test"

        await #expect(throws: URLError.self) { try await client(connection, host: host).ping() }

        #expect(OfflineProbeProtocol.count(host) == attempts)
        #expect(connection.immediateOffline == .offline(.serverDoesNotAnswer))
    }

    @Test func aWaitingDownloadFinishesWhenTheServerAnswersAgain() async throws {
        URLProtocol.registerClass(OutageProtocol.self)
        defer { URLProtocol.unregisterClass(OutageProtocol.self) }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let tracks = TrackStore(
            cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "support/downloads"),
            defaults: defaults,
            fetch: { _, _ in
                guard OutageProtocol.answers else { throw URLError(.cannotConnectToHost) }
                let file = root.appending(path: UUID().uuidString)
                try Data(count: 10).write(to: file)
                return file
            })
        let credentials = CredentialStore(defaults: defaults)
        defer { credentials.clear() }
        let model = AppModel(
            store: credentials, library: Library(cacheURL: root.appending(path: "library.json"), defaults: defaults),
            listener: ListenerData(folder: root.appending(path: "listener")), defaults: defaults, trackStore: tracks)
        // The monitor reports the first network path soon after the start, and that report also resumes downloads.
        // It sets this value, so the wait leaves the server's answer as the only cause of the resume.
        tracks.networkAllowed = false
        for _ in 0..<500 where !tracks.networkAllowed { try await Task.sleep(for: .milliseconds(10)) }
        try #require(tracks.networkAllowed)

        OutageProtocol.answers = true
        let login = ServerCredentials(
            url: URL(string: "https://\(OutageProtocol.host)")!, username: UUID().uuidString, password: "x")
        #expect(await model.connect(login) == nil)
        OutageProtocol.answers = false
        let client = try #require(model.client)
        await #expect(throws: URLError.self) { try await client.probe() }
        #expect(model.connection.immediateOffline == .offline(.serverDoesNotAnswer))
        let work = WorkIndex.Recording(
            id: "r1", album: "Album", songs: [Song(id: "a", title: "Track a", suffix: "mp3")])
        tracks.download(work, title: "Work", client: client)
        for _ in 0..<500 where tracks.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        #expect(tracks.progress["r1"] == 0)
        #expect(!tracks.isDownloaded(work))

        OutageProtocol.answers = true
        try await client.probe()
        for _ in 0..<500 where tracks.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        #expect(tracks.isDownloaded(work))
        #expect(tracks.progress.isEmpty)
    }
}

/// A server of the shared session that goes down and comes back. Only its ping answers, so no other request of the
/// model changes the library.
private final class OutageProtocol: URLProtocol {
    static let host = "outage-\(UUID().uuidString.lowercased()).test"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var isUp = false

    static var answers: Bool {
        get { lock.withLock { isUp } }
        set { lock.withLock { isUp = newValue } }
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard Self.answers, let url = request.url, url.lastPathComponent == "ping",
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class OfflineProbeProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var counts: [String: Int] = [:]
    nonisolated(unsafe) private static var firstTryActions: [String: @MainActor @Sendable () -> Void] = [:]

    static func count(_ host: String) -> Int { lock.withLock { counts[host, default: 0] } }

    /// Runs `action` after the first request to `host` starts and before it ends.
    static func duringFirstTry(_ host: String, _ action: @escaping @MainActor @Sendable () -> Void) {
        lock.withLock { firstTryActions[host] = action }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url!.host!
        let endpoint = request.url!.lastPathComponent
        let (attempt, action) = Self.lock.withLock {
            Self.counts[host, default: 0] += 1
            return (Self.counts[host, default: 0], Self.firstTryActions.removeValue(forKey: host))
        }
        if let action { DispatchQueue.main.sync { MainActor.assumeIsolated { action() } } }
        // The scan status of a change marker is the second request, after the indexes.
        let isSlowScan = host.hasPrefix("scan-") && endpoint == "getScanStatus" && attempt == 2
        if host.hasPrefix("timeout-") || (host.hasPrefix("slow-") && attempt == 1) || isSlowScan {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        if host.hasPrefix("lost-"), attempt == 1 {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        if host.hasPrefix("refused-") {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        if host.hasPrefix("no-network-") {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let body =
            switch endpoint {
            case "getIndexes": #","indexes":{"lastModified":1}"#
            case "getScanStatus": #","scanStatus":{"scanning":false,"lastScan":"2026-10-18T01:29:20Z"}"#
            default: ""
            }
        let text =
            host.hasPrefix("login-")
            ? "<html>Sign in to Wi-Fi</html>"
            : #"{"subsonic-response":{"status":"ok","version":"1.16.1"\#(body)}}"#
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
