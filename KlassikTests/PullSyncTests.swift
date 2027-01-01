import Foundation
import Testing

@testable import Klassik

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The line of the pull to refresh: its texts, its failed state and its bounded background notice.
@MainActor
struct PullSyncTests {
    @MainActor private final class Gate {
        var isOpen = false
        func wait() async { while !isOpen { await Task.yield() } }
    }

    private func makeLibrary() throws -> Library {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        return Library(
            cacheURL: FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json"),
            defaults: defaults)
    }

    private func settle(_ done: () -> Bool) async {
        for _ in 0..<1000 where !done() { await Task.yield() }
    }

    @Test func eachStepHasItsOwnLine() {
        #expect(PullSync.lines(.idle, step: nil, received: 0).isEmpty)
        #expect(PullSync.lines(.syncing, step: .reading, received: 1500) == ["Syncing… 1,500 tracks"])
        #expect(PullSync.lines(.syncing, step: .applyingFilter, received: 9) == ["Applying the classical filter…"])
        #expect(PullSync.lines(.syncing, step: .saving, received: 9) == ["Saving the library on this iPhone…"])
    }

    @Test func anUnreachablePullReportsFailure() async throws {
        let library = try makeLibrary()
        let pull = PullSync()
        let connection = ServerConnection(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        var announced: [String] = []
        pull.announce = { announced.append($0) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RefusingProtocol.self]
        let client = SubsonicClient(
            credentials: ServerCredentials(url: URL(string: "https://down.test")!, username: "joe", password: "x"),
            session: URLSession(configuration: configuration), connection: connection)

        await pull.pull(
            library: library, sync: { await library.sync(with: client) },
            background: {
                Issue.record("An offline pull must not start background work")
                return true
            })

        guard case .failed = pull.phase else {
            Issue.record("Expected a failed pull")
            return
        }
        #expect(connection.immediateOffline.line == "The server does not answer.")
        #expect(announced == [PullSync.lines(pull.phase, step: nil, received: 0).joined(separator: " ")])
    }

    @Test func aFailedProbeShowsTheResultBeforeTheOfflineLine() async throws {
        let library = try makeLibrary()
        let pull = PullSync()
        var announced: [String] = []
        pull.announce = { announced.append($0) }
        await pull.pull(
            library: library,
            sync: { throw PullSync.Blocked(reason: "This iPhone has no network.") },
            background: { false })
        let failure = PullSync.Phase.failed("This iPhone has no network.")
        #expect(pull.phase == failure)
        let lines = PullSync.lines(failure, step: nil, received: 0)
        #expect(announced == [lines.joined(separator: " ")])
        for offline in [OfflineState.online, .offline(.noNetwork)] {
            let content = StatusLineContent.of(sync: failure, step: nil, received: 0, lookup: nil, offline: offline)
            #expect(content == .sync(lines, isRunning: false, isSpoken: true))
        }
    }

    @Test func theDoneLineDescribesBackgroundWorkWithoutNamingAPass() {
        #expect(PullSync.lines(.done(background: false), step: nil, received: 0) == ["Synced just now."])
        #expect(
            PullSync.lines(.done(background: true), step: nil, received: 0)
                == ["Synced just now.", "Dates and pictures arrive bit by bit."])
    }

    @Test func aFailedSyncStaysAndSaysTheLibraryIsKept() async throws {
        let library = try makeLibrary()
        let pull = PullSync()
        var announced: [String] = []
        pull.announce = { announced.append($0) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RefusingProtocol.self]
        let client = SubsonicClient(
            credentials: ServerCredentials(url: URL(string: "https://down.test")!, username: "joe", password: "x"),
            session: URLSession(configuration: configuration))

        await pull.pull(library: library, sync: { await library.sync(with: client) }, background: { false })

        guard case .failed(let error) = pull.phase else {
            Issue.record("Expected a failed phase, got \(pull.phase)")
            return
        }
        #expect(!error.isEmpty)
        let lines = PullSync.lines(pull.phase, step: nil, received: 0)
        #expect(lines.last == "The library on this iPhone stays as it was.")
        // VoiceOver hears the failed line once, with both of its lines.
        #expect(announced == [lines.joined(separator: " ")])
        #expect(library.syncStep == nil)
    }

    @Test func anAutomaticSyncClearsTheFailedPullLineAtItsStart() async throws {
        let library = try makeLibrary()
        let pull = PullSync()
        var announced: [String] = []
        pull.announce = { announced.append($0) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RefusingProtocol.self]
        let offline = SubsonicClient(
            credentials: ServerCredentials(url: URL(string: "https://down.test")!, username: "joe", password: "x"),
            session: URLSession(configuration: configuration))
        await pull.pull(library: library, sync: { await library.sync(with: offline) }, background: { false })
        guard case .failed = pull.phase else {
            Issue.record("Expected the offline pull to fail")
            return
        }
        announced.removeAll()
        let host = "waiting-\(UUID().uuidString).test"
        let client = server(host)

        let automatic = Task { await library.sync(with: client) }
        await settle { library.isSyncing }
        #expect(library.isSyncing)
        #expect(pull.phase == .idle)
        #expect(announced.isEmpty)

        PullServerProtocol.resume(host)
        await automatic.value
        #expect(library.songs.map(\.id) == ["a-1"])
        #expect(pull.phase == .idle)
        #expect(announced.isEmpty)

        await library.sync(with: offline)
        #expect(pull.phase == .idle)
        #expect(announced.isEmpty)
    }

    @Test func aCacheWriteFailureAfterTheLibraryIsShownKeepsTheDoneLine() async throws {
        let parent = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: parent)
        defer { try? FileManager.default.removeItem(at: parent) }
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let library = Library(cacheURL: parent.appending(path: "library.json"), defaults: defaults)
        let pull = PullSync()
        var announced: [String] = []
        pull.announce = { announced.append($0) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PullServerProtocol.self]
        let client = SubsonicClient(
            credentials: ServerCredentials(url: URL(string: "https://up.test")!, username: "joe", password: "x"),
            session: URLSession(configuration: configuration))

        await pull.pull(library: library, sync: { await library.sync(with: client) }, background: { false })

        #expect(library.songs.map(\.id) == ["a-1"])
        #expect(library.syncedAt != nil)
        #expect(library.syncError != nil, "The cache path must reject the write")
        #expect(pull.phase == .done(background: false))
        #expect(announced == ["Synced just now."])
    }

    @Test func theLineClosesWhileBackgroundWorkStillRuns() async throws {
        let library = try makeLibrary()
        let pull = PullSync()
        var announced: [String] = []
        pull.announce = { announced.append($0) }
        pull.hold = .zero
        let gate = Gate()
        var finished = false
        let work = Task {
            await gate.wait()
            finished = true
        }
        await pull.pull(library: library, sync: {}, background: { !finished })
        #expect(pull.phase == .done(background: true))
        await settle { pull.phase == .idle }
        #expect(pull.phase == .idle)
        #expect(!finished)
        #expect(
            announced == [
                "Synced just now. Dates and pictures arrive bit by bit."
            ])
        gate.isOpen = true
        await work.value
        #expect(finished)
        #expect(pull.phase == .idle)
    }

    @Test func cancellingAPullStopsWaitingForAnAutomaticSync() async throws {
        let library = try makeLibrary()
        let pull = PullSync()
        var announced: [String] = []
        pull.announce = { announced.append($0) }
        let host = "waiting-\(UUID().uuidString).test"
        let client = server(host)
        let automatic = Task { await library.sync(with: client) }
        await settle { library.isSyncing }
        #expect(library.isSyncing)
        var returned = false
        let waiting = Task {
            await pull.pull(library: library, sync: {}, background: { false })
            returned = true
        }
        await settle { pull.phase == .syncing }

        waiting.cancel()
        await settle { returned }
        #expect(returned)
        #expect(library.isSyncing)
        #expect(pull.phase == .idle)
        #expect(announced.isEmpty)

        PullServerProtocol.resume(host)
        await automatic.value
        await waiting.value
    }

    @Test func aCancelledPullCannotCloseANewerPull() async throws {
        let library = try makeLibrary()
        let pull = PullSync()
        pull.announce = { _ in }
        pull.hold = .seconds(30)
        let host = "waiting-\(UUID().uuidString).test"
        let client = server(host)
        let automatic = Task { await library.sync(with: client) }
        await settle { library.isSyncing }
        var returned = false
        let waiting = Task {
            await pull.pull(library: library, sync: {}, background: { false })
            returned = true
        }
        await settle { pull.phase == .syncing }
        var newerStarted = false
        let newer = Task {
            await pull.pull(library: library, sync: { newerStarted = true }, background: { false })
        }
        await settle { newerStarted }
        #expect(newerStarted)

        waiting.cancel()
        await settle { returned }
        #expect(returned)
        #expect(pull.phase == .syncing)

        PullServerProtocol.resume(host)
        await automatic.value
        await newer.value
        await waiting.value
        #expect(pull.phase == .done(background: false))
    }

    private func server(_ host: String) -> SubsonicClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PullServerProtocol.self]
        return SubsonicClient(
            credentials: ServerCredentials(url: URL(string: "https://\(host)")!, username: "joe", password: "x"),
            session: URLSession(configuration: configuration))
    }

    @Test func aNewPullEndsTheOldLine() async throws {
        let library = try makeLibrary()
        let pull = PullSync()
        pull.announce = { _ in }
        pull.hold = .zero
        await pull.pull(library: library, sync: {}, background: { true })
        pull.hold = .seconds(30)
        await pull.pull(library: library, sync: {}, background: { false })
        await settle { pull.phase == .idle }

        // The ended line must not close the new one; the new line holds for the hold time.
        #expect(pull.phase == .done(background: false))
    }
}

private final class RefusingProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

private final class PullServerProtocol: URLProtocol {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var waiting: [String: PullServerProtocol] = [:]
    private nonisolated(unsafe) static var released: Set<String> = []

    static func resume(_ host: String) {
        let pending = lock.withLock {
            released.insert(host)
            return waiting.removeValue(forKey: host)
        }
        pending?.respond()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let host = request.url?.host ?? ""
        if host.hasPrefix("waiting-"),
            Self.lock.withLock({
                guard !Self.released.contains(host) else { return false }
                Self.waiting[host] = self
                return true
            })
        {
            return
        }
        respond()
    }
    private func respond() {
        let body: String
        switch request.url?.lastPathComponent {
        case "getIndexes": body = #""indexes":{"lastModified":1}"#
        case "getScanStatus": body = #""scanStatus":{"scanning":false,"lastScan":"2026-10-18T01:29:20Z"}"#
        default: body = #""searchResult3":{"song":[{"id":"a-1","title":"Movement 1","album":"a","albumId":"a"}]}"#
        }
        let json = #"{"subsonic-response":{"status":"ok","version":"1.16.1",\#(body)}}"#
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
