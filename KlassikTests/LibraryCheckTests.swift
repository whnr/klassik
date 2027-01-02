import Foundation
import Testing

@testable import Klassik

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// A server by host name: `changed` answers with a new change marker, `rescanned` with a new scan date, `down`
/// refuses every call, `empty` holds no song, and a host that contains `scanfail` times out on the scan status.
private final class CheckServerProtocol: URLProtocol {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var calls: [String: Int] = [:]

    private nonisolated(unsafe) static var markerCalls: [String: Int] = [:]

    static func markerRequests(from host: String) -> Int {
        lock.withLock { markerCalls[host, default: 0] }
    }

    static func songRequests(from host: String) -> Int {
        lock.withLock { calls[host, default: 0] }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let host = request.url?.host ?? ""
        let path = request.url?.lastPathComponent ?? ""
        if host.hasPrefix("down") {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        if path == "getIndexes" {
            Self.lock.withLock { Self.markerCalls[host, default: 0] += 1 }
            if host.hasPrefix("slow") { Thread.sleep(forTimeInterval: 0.5) }
        }
        if path == "getScanStatus", host.contains("scanfail") {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        if path == "search3" { Self.lock.withLock { Self.calls[host, default: 0] += 1 } }
        let body: String
        switch path {
        case "getIndexes":
            body = #""indexes":{"lastModified":\#(host.hasPrefix("changed") ? 2 : 1)}"#
        case "getScanStatus":
            let day = host.hasPrefix("rescanned") ? 19 : 18
            body = #""scanStatus":{"scanning":false,"lastScan":"2026-10-\#(day)T01:29:20Z"}"#
        case "search3" where host.hasPrefix("empty"):
            body = #""searchResult3":{}"#
        case "search3" where host.hasPrefix("plays"):
            let heard = Self.songRequests(from: host) >= 3
            let play = heard ? #", "playCount":1,"played":"1970-01-01T00:16:40Z""# : ""
            let tags = #""genre":"Classical","displayComposer":"Fixture","works":[{"name":"Work"}]"#
            let track = #""id":"a-1","title":"Movement 1","album":"a","albumId":"a""#
            body = #""searchResult3":{"song":[{\#(track),\#(tags)\#(play)}]}"#
        default:
            body = #""searchResult3":{"song":[{"id":"a-1","title":"Movement 1","album":"a","albumId":"a"}]}"#
        }
        let json = #"{"subsonic-response":{"status":"ok","version":"1.16.1",\#(body)}}"#
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
struct LibraryCheckTests {
    private func client(_ host: String) -> SubsonicClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CheckServerProtocol.self]
        return SubsonicClient(
            credentials: ServerCredentials(url: URL(string: "https://\(host)")!, username: "joe", password: "x"),
            session: URLSession(configuration: configuration))
    }

    private func makeLibrary() throws -> Library {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        return Library(
            cacheURL: FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json"),
            defaults: defaults)
    }

    private func roles(_ library: Library) -> [String] {
        let filters = library.searchFilters
        return filters.choices(in: .roles, conditions: [], pool: filters.pool(of: nil)).map(\.term.name)
    }

    private func settle(_ done: () -> Bool) async throws {
        var waits = 0
        while !done(), waits < 500 {
            try await Task.sleep(for: .milliseconds(10))
            waits += 1
        }
    }

    @Test func localPlayFollowsTheLibraryThroughSync() async throws {
        let server = client("plays-\(UUID().uuidString).test")
        let library = try makeLibrary()
        let offline = InMemoryServer(listeningDataKey: server.listeningDataKey)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let history = PlaybackHistory(server: offline, defaults: defaults, now: { Date(timeIntervalSince1970: 1000) })
        library.projectedPlays = history.projectedPlays
        library.confirmPlays = history.confirmPlays
        history.onPlay = { [weak library] id in library?.localPlay(id) }
        history.playContext = { [weak library] id in library?.playContext(id) ?? (nil, nil) }
        await library.sync(with: server)
        try await settle { library.hasSearchFilters }
        let first = try #require(library.index.listRecordings.first)
        let item = QueueItem(work: first.work, recording: first.recording)
        #expect(!first.recording.isHeard)
        await offline.setFailure(true)
        library.filter = ClassicalFilter([[.genre("Classical")], [.hasWork]])
        history.hear(item: item, movement: 0, position: 240, duration: 600, enabled: true)
        #expect(library.index.listRecordings.first?.recording.isHeard == true)
        let never = [Search.Condition(terms: [.neverHeard])]
        #expect(library.searchFilters.narrow(nil, by: never).results.works.isEmpty)
        await library.filterSettled()
        #expect(library.index.listRecordings.first?.recording.isHeard == true)
        #expect(library.searchFilters.narrow(nil, by: never).results.works.isEmpty)
        await history.flush()
        await offline.setFailure(false)
        history.retryScrobbles()
        await history.flush()
        await library.sync(with: server)
        #expect(library.index.listRecordings.first?.recording.songs.first?.playCount == 1)
        #expect(library.songs.first?.playCount == nil)
        await library.sync(with: server)
        #expect(library.index.listRecordings.first?.recording.songs.first?.playCount == 1)
        #expect(library.songs.first?.playCount == 1)
        #expect(history.projectedPlays(over: library.songs).isEmpty)
    }

    /// After a sign out, the library is empty until the first sync of the next account ends. The filter sheet must
    /// not say that a kind has no term in that time.
    @Test func aClearedLibraryDoesNotCountItsTermsAsReady() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let server = client("cleared.test")
        try LibraryCache(
            server: server.credentials.url, username: server.credentials.username, syncedAt: .now,
            songs: RolesPageTests.songs
        )
        .write(to: url)
        let library = Library(cacheURL: url, defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        await library.load(for: server.credentials)
        library.filter = ClassicalFilter([[.genreContains("Piano")]])
        await library.filterBuild?.value
        try await settle { library.hasSearchFilters }
        #expect(library.hasSearchFilters)
        #expect(!roles(library).isEmpty)

        library.clear()
        #expect(!library.hasSearchFilters)

        // The terms of the empty index arrive in the same turn that ends their build.
        try await settle { roles(library).isEmpty }
        #expect(roles(library).isEmpty)
        #expect(!library.hasSearchFilters)
    }

    /// A finished sync that found no song is an answer, so the sheet may say that a kind has no term.
    @Test func anEmptyLibraryCountsItsTermsAsReadyAfterTheSync() async throws {
        let library = try makeLibrary()
        library.clear()

        await library.sync(with: client("empty-\(UUID().uuidString.prefix(8)).test"))
        try await settle { library.hasSearchFilters }

        #expect(library.syncError == nil)
        #expect(library.songs.isEmpty)
        #expect(library.hasSearchFilters)
        #expect(roles(library).isEmpty)
    }

    @Test func aCheckWithoutChangeKeepsTheLastChangeAndShowsTheCheck() async throws {
        let library = try makeLibrary()
        let host = "same-\(UUID().uuidString.prefix(8)).test"
        await library.sync(with: client(host))
        let changedAt = try #require(library.syncedAt)
        #expect(library.unchangedCheck == nil)
        #expect(library.statusText?.hasPrefix("Synced") == true)

        await library.syncIfChanged(with: client(host))

        #expect(library.syncedAt == changedAt)
        #expect(try #require(library.checkedAt) > changedAt)
        #expect(CheckServerProtocol.songRequests(from: host) == 1)
        let text = try #require(library.statusText)
        #expect(text.hasPrefix("Checked"))
        #expect(text.hasSuffix(", no changes."))
        #expect(library.unchangedCheck == library.checkedAt)
    }

    @Test func aChangeRunsTheSync() async throws {
        let library = try makeLibrary()
        let host = "changed-\(UUID().uuidString.prefix(8)).test"
        await library.sync(with: client("old-\(host)"))
        let before = try #require(library.syncedAt)

        await library.syncIfChanged(with: client(host))

        #expect(try #require(library.syncedAt) > before)
        #expect(CheckServerProtocol.songRequests(from: host) == 1)
        #expect(library.unchangedCheck == nil)
    }

    @Test func aFailedScanReadAfterAGoodSyncRunsNoSync() async throws {
        let library = try makeLibrary()
        let id = UUID().uuidString.prefix(8)
        let host = "scanfail-\(id).test"
        await library.sync(with: client("good-\(id).test"))
        let changedAt = try #require(library.syncedAt)

        await library.syncIfChanged(with: client(host))

        #expect(library.syncedAt == changedAt)
        #expect(CheckServerProtocol.songRequests(from: host) == 0)
    }

    @Test func aNewIndexDateRunsTheSyncWhenTheScanReadFails() async throws {
        let library = try makeLibrary()
        let id = UUID().uuidString.prefix(8)
        let host = "changed-scanfail-\(id).test"
        await library.sync(with: client("good-\(id).test"))

        await library.syncIfChanged(with: client(host))

        #expect(CheckServerProtocol.songRequests(from: host) == 1)
    }

    @Test func aNewScanDateRunsTheSync() async throws {
        let library = try makeLibrary()
        let host = "rescanned-\(UUID().uuidString.prefix(8)).test"
        await library.sync(with: client("good-\(host)"))

        await library.syncIfChanged(with: client(host))

        #expect(CheckServerProtocol.songRequests(from: host) == 1)
    }

    @Test func aSyncWithoutAScanDateSyncsAgainWhenTheScanDateArrives() async throws {
        let library = try makeLibrary()
        let host = "\(UUID().uuidString.prefix(8)).test"
        await library.sync(with: client("scanfail-\(host)"))

        await library.syncIfChanged(with: client(host))

        #expect(CheckServerProtocol.songRequests(from: host) == 1)
    }

    @Test func aFailedScanReadMatchesAKnownScanDate() {
        #expect(SubsonicClient.isSameLibrary(known: "1|2026-10-18T01:29:20Z", current: "1|?"))
        #expect(!SubsonicClient.isSameLibrary(known: "1|2026-10-18T01:29:20Z", current: "2|?"))
    }

    @Test func aFailedCheckStaysQuiet() async throws {
        let library = try makeLibrary()
        await library.sync(with: client("up-\(UUID().uuidString.prefix(8)).test"))
        let before = library.checkedAt

        await library.syncIfChanged(with: client("down-\(UUID().uuidString.prefix(8)).test"))

        #expect(library.syncError == nil)
        #expect(library.checkedAt == before)
        #expect(library.statusText?.hasPrefix("Synced") == true)
    }

    /// Foreground and reconnect call the same check.
    @Test func theForegroundCheckLeavesTheLibraryAloneWhenNothingChanged() async throws {
        let library = try makeLibrary()
        let host = "same-\(UUID().uuidString.prefix(8)).test"
        await library.sync(with: client(host))
        let changedAt = library.syncedAt

        await AppModel.checkForChanges(library: library, client: client(host))
        await AppModel.checkForChanges(library: library, client: client(host))

        #expect(library.syncedAt == changedAt)
        #expect(library.unchangedCheck != nil)
        #expect(CheckServerProtocol.songRequests(from: host) == 1)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func aCheckDuringACheckDoesNothing() async throws {
        let library = try makeLibrary()
        let host = "slow-\(UUID().uuidString.prefix(8)).test"
        await library.sync(with: client(host))
        let before = CheckServerProtocol.markerRequests(from: host)

        let first = Task { await library.syncIfChanged(with: client(host)) }
        await waitUntil { library.isChecking }
        #expect(library.isChecking)
        await library.syncIfChanged(with: client(host))
        await first.value

        #expect(CheckServerProtocol.markerRequests(from: host) - before == 1)
    }

    @Test func aCheckDuringASyncDoesNothing() async throws {
        let library = try makeLibrary()
        let host = "slow-\(UUID().uuidString.prefix(8)).test"
        await library.sync(with: client(host))
        let before = CheckServerProtocol.markerRequests(from: host)

        let running = Task { await library.sync(with: client(host)) }
        await waitUntil { library.isSyncing }
        #expect(library.isSyncing)
        await library.syncIfChanged(with: client(host))
        await running.value

        #expect(CheckServerProtocol.markerRequests(from: host) - before == 1)
    }

    @Test func theDiagnosticsRowShowsDateAndTimeOnlyForAnUnchangedCheck() async throws {
        let library = try makeLibrary()
        let host = "same-\(UUID().uuidString.prefix(8)).test"
        #expect(library.unchangedCheckRow == nil)
        await library.sync(with: client(host))
        #expect(library.unchangedCheckRow == nil)

        await library.syncIfChanged(with: client(host))

        let checked = try #require(library.checkedAt)
        let expected = "Checked \(checked.formatted(date: .abbreviated, time: .standard)), no changes"
        #expect(library.unchangedCheckRow == expected)
    }
}

/// Fails the first call of a host with a time-out, then answers.
private final class StallOnceProtocol: URLProtocol {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var failed: Set<String> = []
    private nonisolated(unsafe) static var seen: [String: [TimeInterval]] = [:]

    static func timeouts(_ host: String) -> [TimeInterval] { lock.withLock { seen[host] ?? [] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let host = request.url?.host ?? ""
        Self.lock.withLock { Self.seen[host, default: []].append(request.timeoutInterval) }
        if Self.lock.withLock({ Self.failed.insert(host).inserted }) {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let json = #"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct StalledReadTests {
    private func client(_ host: String) -> SubsonicClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StallOnceProtocol.self]
        return SubsonicClient(
            credentials: ServerCredentials(url: URL(string: "https://\(host)")!, username: "joe", password: "x"),
            session: URLSession(configuration: configuration))
    }

    @Test func aReadThatTimesOutRunsOnceMore() async throws {
        let info = try await client("stall-\(UUID().uuidString.prefix(8)).test").ping()
        #expect(info.apiVersion == "1.16.1")
    }

    @Test func startUpReadsUseTheShortTimeoutAndWritesDoNot() async throws {
        let host = "limits-\(UUID().uuidString.prefix(8)).test"
        let client = client(host)
        _ = try await client.ping()
        #expect(StallOnceProtocol.timeouts(host).allSatisfy { $0 == SubsonicClient.quickReadTimeout })
        try await client.setStar(.songs(["s1"]), isSet: true)
        let defaultTimeout = URLRequest(url: URL(string: "https://x.test")!).timeoutInterval
        #expect(StallOnceProtocol.timeouts(host).last == defaultTimeout)
    }

    @Test func aTimedOutWriteIsNotRepeated() async throws {
        let client = client("write-\(UUID().uuidString.prefix(8)).test")
        await #expect(throws: URLError.self) { try await client.scrobble(id: "s1", time: Date()) }
    }

    @Test func changeMarkerRequestsAllUseTheShortTimeout() async throws {
        let host = "marker-\(UUID().uuidString.prefix(8)).test"
        _ = try await client(host).changeMarker()
        let timeouts = StallOnceProtocol.timeouts(host)
        #expect(!timeouts.isEmpty)
        #expect(timeouts.allSatisfy { $0 == SubsonicClient.quickReadTimeout })
    }

    @Test func aTimedOutSongPageIsNotRepeated() async throws {
        let host = "songs-\(UUID().uuidString.prefix(8)).test"
        let client = client(host)
        await #expect(throws: URLError.self) { try await client.songs(offset: 0, count: 500) }
        #expect(StallOnceProtocol.timeouts(host).count == 1)
    }
}
