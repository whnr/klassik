import Foundation
import Testing

@testable import Klassik

@MainActor
struct ConnectionPresentationTests {
    private func connection(_ clock: StatusClock) throws -> ServerConnection {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        return ServerConnection(defaults: defaults, sleep: clock.sleep(for:))
    }

    @Test func coldStartWaitsForTheFirstAnswerWithoutGoingOffline() async throws {
        let clock = StatusClock()
        let connection = try self.connection(clock)
        defer {
            connection.retire()
            clock.finish()
        }
        #expect(connection.displayedOffline == .online)
        await clock.advance(by: .seconds(12))
        #expect(connection.displayedOffline == .online)
        connection.report()
        #expect(connection.displayedOffline == .online)
    }

    @Test func aShortDropAndASecondDropEachNeedFiveSeconds() async throws {
        let clock = StatusClock()
        let connection = try self.connection(clock)
        defer {
            connection.retire()
            clock.finish()
        }
        connection.networkChanged(to: .none)
        #expect(connection.immediateOffline == .offline(.noNetwork))
        #expect(connection.displayedOffline == .online)
        await clock.waitForSleep(1)
        await clock.advance(by: .seconds(4))
        connection.networkChanged(to: .wifi)
        connection.networkChanged(to: .none)
        await clock.waitForSleep(2)
        await clock.advance(by: .seconds(4))
        #expect(connection.displayedOffline == .online)
        await clock.advance(by: .seconds(1))
        #expect(connection.displayedOffline == .offline(.noNetwork))
        connection.networkChanged(to: .wifi)
        #expect(connection.displayedOffline == .online)
    }

    @Test func airplaneModeCountsAfterFiveSecondsEvenWithRepeatedPathReports() async throws {
        let clock = StatusClock()
        let connection = try self.connection(clock)
        defer {
            connection.retire()
            clock.finish()
        }
        connection.networkChanged(to: .none)
        await clock.waitForSleep(1)
        await clock.advance(by: .seconds(3))
        connection.networkChanged(to: .none)
        connection.report(URLError(.notConnectedToInternet))
        await clock.advance(by: .seconds(2))
        #expect(connection.displayedOffline == .offline(.noNetwork))
        connection.networkChanged(to: .wifi)
        #expect(connection.displayedOffline == .online)
    }

    @Test func noAnswerCountsAfterFiveSecondsAndAnAnswerEndsItAtOnce() async throws {
        let clock = StatusClock()
        let connection = try self.connection(clock)
        defer {
            connection.retire()
            clock.finish()
        }
        connection.report(URLError(.timedOut))
        #expect(connection.readAheadMode == .offline)
        #expect(connection.displayedOffline == .online)
        await clock.waitForSleep(1)
        await clock.advance(by: .seconds(4))
        connection.report()
        connection.reportPlayback(.unreachable)
        await clock.waitForSleep(2)
        await clock.advance(by: .seconds(4))
        #expect(connection.displayedOffline == .online)
        await clock.advance(by: .seconds(1))
        #expect(connection.displayedOffline == .offline(.serverDoesNotAnswer))
        connection.report()
        #expect(connection.displayedOffline == .online)
        #expect(connection.readAheadMode == .normal)
    }

    @Test(arguments: [Duration.seconds(1), .seconds(3600)])
    func anUnconfirmedOutageDoesNotAgeInTheBackground(_ away: Duration) async throws {
        let clock = StatusClock()
        let connection = try self.connection(clock)
        defer {
            connection.retire()
            clock.finish()
        }
        connection.report(URLError(.timedOut))
        await clock.waitForSleep(1)
        await clock.advance(by: .seconds(3))
        connection.enterBackground()
        await clock.advance(by: away)
        connection.enterForeground()
        await clock.waitForSleep(2)
        await clock.advance(by: .seconds(4))
        #expect(connection.displayedOffline == .online)
        await clock.advance(by: .seconds(1))
        #expect(connection.displayedOffline == .offline(.serverDoesNotAnswer))
        connection.report()
        #expect(connection.displayedOffline == .online)
    }

    @Test func aFailureReportedInTheBackgroundDoesNotFlashOnReturn() async throws {
        let clock = StatusClock()
        let connection = try self.connection(clock)
        defer {
            connection.retire()
            clock.finish()
        }
        connection.enterBackground()
        connection.networkChanged(to: .none)
        await clock.advance(by: .seconds(3600))
        #expect(connection.displayedOffline == .online)
        connection.enterForeground()
        await clock.waitForSleep(1)
        await clock.advance(by: .seconds(2))
        connection.networkChanged(to: .wifi)
        connection.report()
        await clock.advance(by: .seconds(10))
        #expect(connection.displayedOffline == .online)
    }

    @Test func stayOfflineTakesEffectAtOnceAndCancelsThePendingOutage() async throws {
        let clock = StatusClock()
        let connection = try self.connection(clock)
        defer {
            connection.retire()
            clock.finish()
        }
        connection.networkChanged(to: .none)
        await clock.waitForSleep(1)
        connection.staysOffline = true
        #expect(connection.displayedOffline == .offline(.chosen))
        #expect(!connection.allowsRequests)
        await clock.advance(by: .seconds(10))
        #expect(connection.displayedOffline == .offline(.chosen))
        connection.staysOffline = false
        #expect(connection.displayedOffline == .online)
        await clock.waitForSleep(2)
        await clock.advance(by: .seconds(5))
        #expect(connection.displayedOffline == .offline(.noNetwork))
    }
}
