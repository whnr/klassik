import Foundation
import Testing

@testable import Klassik

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The line of the pull to refresh: its texts, its failed state and the order of the background passes.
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
        #expect(PullSync.lines(.syncing, step: .applyingRules, received: 9) == ["Applying the classical rules…"])
        #expect(PullSync.lines(.syncing, step: .saving, received: 9) == ["Saving the library on this iPhone…"])
    }

    @Test func theDoneLineNamesThePassAndNoCount() {
        #expect(PullSync.lines(.done(nil), step: nil, received: 0) == ["Synced just now."])
        #expect(
            PullSync.lines(.done(.works), step: nil, received: 0)
                == ["Synced just now.", "In the background: looking up works on MusicBrainz…"])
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

        await pull.pull(library: library, sync: { await library.sync(with: client) }, passes: { [] })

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

    @Test func thePassesAreNamedOneByOneAndAPassWithNoWorkIsSkipped() async throws {
        let library = try makeLibrary()
        let pull = PullSync()
        var announced: [String] = []
        pull.announce = { announced.append($0) }
        pull.hold = .zero
        let covers = Gate()
        let works = Gate()
        let passes = [
            PullSync.Source(kind: .covers, isRunning: { true }, finish: { await covers.wait() }),
            PullSync.Source(kind: .people, isRunning: { false }, finish: {}),
            PullSync.Source(kind: .works, isRunning: { true }, finish: { await works.wait() }),
        ]

        await pull.pull(library: library, sync: {}, passes: { passes })
        // The pull ends with the saved library, and the line goes on.
        #expect(pull.phase == .done(nil) || pull.phase == .done(.covers))
        await settle { pull.phase == .done(.covers) }
        #expect(pull.phase == .done(.covers))

        covers.isOpen = true
        await settle { pull.phase == .done(.works) }
        #expect(pull.phase == .done(.works))

        works.isOpen = true
        await settle { pull.phase == .idle }
        #expect(pull.phase == .idle)
        // Only the done line is announced, never a pass.
        #expect(announced == ["Synced just now."])
    }

    @Test func aNewPullEndsTheOldLine() async throws {
        let library = try makeLibrary()
        let pull = PullSync()
        pull.announce = { _ in }
        pull.hold = .zero
        let hold = Gate()
        let slow = [PullSync.Source(kind: .covers, isRunning: { true }, finish: { await hold.wait() })]
        await pull.pull(library: library, sync: {}, passes: { slow })
        await settle { pull.phase == .done(.covers) }

        pull.hold = .seconds(30)
        await pull.pull(library: library, sync: {}, passes: { [] })
        hold.isOpen = true
        await settle { pull.phase == .idle }

        // The ended line must not close the new one; the new line holds for the hold time.
        #expect(pull.phase == .done(nil))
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

#if !canImport(FoundationNetworking)
    extension RefusingProtocol: @unchecked Sendable {}
#endif
