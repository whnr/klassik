import Foundation
import Testing

@testable import Klassik
@testable import KlassikEngine

extension ServerConnection.Network {
    static let wifi = Self()
    static let cellular = Self(cellular: true, expensive: true)
    static let none = Self(satisfied: false)
}

/// The rules of the connection: whether requests may go, which data mode holds and what an error means.
@MainActor
struct ServerConnectionTests {
    private func makeDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "ServerConnectionTests.\(UUID().uuidString)"))
    }

    // MARK: Data mode

    @Test func theChoiceIsOfflineOnEveryNetwork() throws {
        let connection = ServerConnection(defaults: try makeDefaults())
        for network in [ServerConnection.Network.wifi, .cellular, .none] {
            connection.networkChanged(to: network)
            connection.staysOffline = false
            #expect(connection.dataMode == network.dataMode)
            #expect(connection.allowsRequests)
            connection.staysOffline = true
            #expect(connection.dataMode == .offline)
            #expect(connection.immediateOffline == .offline(.chosen))
            #expect(!connection.allowsRequests)
        }
    }

    @Test func theChoiceHoldsAfterARestart() throws {
        let defaults = try makeDefaults()
        ServerConnection(defaults: defaults).staysOffline = true
        let restarted = ServerConnection(defaults: defaults)
        #expect(restarted.staysOffline)
        #expect(restarted.displayedOffline == .offline(.chosen))
        #expect(!restarted.allowsRequests)
    }

    /// A download may still try a server that did not answer, but read-ahead starts nothing.
    @Test func aServerThatDoesNotAnswerStopsReadAheadOnly() throws {
        let connection = ServerConnection(defaults: try makeDefaults())
        connection.report(URLError(.timedOut))
        #expect(connection.immediateOffline == .offline(.serverDoesNotAnswer))
        #expect(connection.dataMode == .normal)
        #expect(connection.readAheadMode == .offline)
        connection.report()
        #expect(connection.readAheadMode == .normal)
    }

    /// Low Data Mode limits music, but not the small requests for people.
    @Test func onlyAMeteredOrMissingNetworkStopsLongRuns() throws {
        let connection = ServerConnection(defaults: try makeDefaults())
        #expect(connection.suitsLongRuns)
        connection.networkChanged(to: ServerConnection.Network(constrained: true))
        #expect(connection.suitsLongRuns)
        #expect(connection.dataMode == .constrained)
        connection.networkChanged(to: .cellular)
        #expect(!connection.suitsLongRuns)
        connection.networkChanged(to: .none)
        #expect(!connection.suitsLongRuns)
    }

    // MARK: Reports

    @Test func onlyANewPathReportsAPath() throws {
        let connection = ServerConnection(defaults: try makeDefaults())
        var paths = 0
        var modes: [DataMode] = []
        connection.onPath = { paths += 1 }
        connection.onDataMode = { modes.append($0) }
        connection.networkChanged(to: ServerConnection.Network(lowPower: true), pathChanged: false)
        #expect(paths == 0)
        connection.networkChanged(to: .none)
        #expect(paths == 1)
        #expect(modes == [.normal, .constrained])
    }

    @Test func onlyTheFirstAnswerAfterNoAnswerIsReported() throws {
        let connection = ServerConnection(defaults: try makeDefaults())
        var answers = 0
        connection.onAnswer = { answers += 1 }
        connection.report()
        #expect(answers == 0)
        connection.reportPlayback(.unreachable)
        connection.report()
        #expect(answers == 1)
        #expect(connection.playbackTrouble == nil)
        connection.report()
        #expect(answers == 1)
        connection.report(URLError(.timedOut))
        connection.report(SubsonicError.http(status: 500))
        #expect(answers == 2)
        #expect(connection.trouble == .refused)
    }

    /// An answer to another request does not take back what the server refused to play.
    @Test func anAnswerKeepsARefusedTrack() throws {
        let connection = ServerConnection(defaults: try makeDefaults())
        connection.reportPlayback(.refused)
        connection.report()
        #expect(connection.playbackTrouble == .refused)
    }

    // MARK: What an error means

    @Test func aLoginPageIsNoAnswerForPlayback() {
        #expect(ServerTrouble(SubsonicError.notSubsonic) == .unreachable)
        #expect(AppFailureMapper().serverFailure(for: SubsonicError.notSubsonic) == .unreachable)
    }

    @Test(arguments: [CancellationError(), URLError(.cancelled)] as [any Error])
    func aCancelledRequestSaysNothing(error: any Error) throws {
        #expect(ServerTrouble(error) == nil)
        let connection = ServerConnection(defaults: try makeDefaults())
        connection.report(error)
        #expect(connection.trouble == nil)
        connection.report(URLError(.timedOut))
        connection.report(error)
        #expect(connection.trouble == .unreachable)
    }

    /// The engine shows an error text for a load without a server cause, and a cancel needs none.
    @Test func aCancelledLoadPausesWithoutAnErrorText() {
        #expect(AppFailureMapper().serverFailure(for: URLError(.cancelled)) == .unreachable)
    }

    @Test func favouritesReadALoginPageAndACancelLikeEveryRequest() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(cacheURL: root.appending(path: "library.json"), defaults: try makeDefaults())
        let server = FavouriteFixture()
        let url = try #require(URL(string: "https://music.example.org"))
        let store = DeviceStore(server: url, username: "joe", folder: root.appending(path: "listeners"))
        let order = RecordingOrder(library: library, store: store, server: server)
        await server.configure(Starred(), failure: URLError(.cancelled))
        await order.toggle(.album("a"))
        #expect(order.serverTrouble == nil)
        await server.configure(Starred(), failure: SubsonicError.notSubsonic)
        await order.synchronize()
        #expect(order.serverTrouble == .unreachable)
        await server.configure(Starred(), failure: URLError(.cancelled))
        await order.synchronize()
        #expect(order.serverTrouble == .unreachable)
        #expect(order.isFavourite(album: "a"))
        await server.configure(Starred())
        await order.synchronize()
        #expect(order.serverTrouble == nil)
        #expect(await server.writes == [["album:a"]])
    }

    @Test func listeningDataReadsALoginPageAndACancelLikeEveryRequest() async throws {
        let server = InMemoryServer()
        let history = PlaybackHistory(server: server, defaults: try makeDefaults())
        func save(_ error: (any Error)?) async {
            await server.setSaveError(error)
            history.save(items: [], movement: 0, position: 0)
            await history.flush()
        }
        await save(URLError(.cancelled))
        #expect(history.trouble == nil)
        await save(SubsonicError.notSubsonic)
        #expect(history.trouble == .unreachable)
        await save(URLError(.cancelled))
        #expect(history.trouble == .unreachable)
        await save(nil)
        #expect(history.trouble == nil)
    }
}
