import Foundation
import Synchronization
import Testing

@testable import Klassik

/// A clock that moves only when the pacer sleeps.
final class SteppingClock: Sendable {
    private let start = ContinuousClock.now
    private let log = Mutex<[Duration]>([])

    var date: Date {
        let seconds = sleeps.reduce(0.0) { sum, duration in
            sum + Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        }
        return Date(timeIntervalSince1970: 0) + seconds
    }

    var sleeps: [Duration] { log.withLock { $0 } }
    var now: ContinuousClock.Instant { start + sleeps.reduce(.zero, +) }
    /// Without a gap between requests, so that each sleep is a hold.
    var pacer: Pacer { paced(every: 0) }

    func paced(every interval: Double) -> Pacer {
        Pacer(interval: interval, sleep: { self.advance($0) }, now: { self.now })
    }

    func advance(_ duration: Duration) {
        log.withLock { $0.append(duration) }
    }
}

/// MusicBrainz and SPARQL refuse requests for a while. One hold then stops every request to that service.
struct PacerTests {
    private final class Service: Sendable {
        private let answers: Mutex<[Web.Response]>
        private let count = Mutex(0)
        var sent: Int { count.withLock { $0 } }

        /// The last answer repeats.
        init(_ answers: Web.Response...) { self.answers = Mutex(answers) }

        var fetch: Web.Fetch {
            { _ in
                self.count.withLock { $0 += 1 }
                return self.answers.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
            }
        }
    }

    private static let ok = Web.Response(data: Data(), status: 200)
    private static let request = URLRequest(url: MusicBrainz.base)

    private static func refusal(_ status: Int = 503, retryAfter: Double? = nil) -> Web.Response {
        Web.Response(data: Data(), status: status, retryAfter: retryAfter)
    }

    private func send(_ pacer: Pacer, _ fetch: @escaping Web.Fetch) async throws -> Int {
        try await pacer.send(Self.request, isThrottle: { $0.status != 200 }, fetch: fetch).status
    }

    @Test func aRefusedRequestGoesOutAgainAfterTheHold() async throws {
        let clock = SteppingClock()
        let service = Service(Self.refusal(retryAfter: 30), Self.ok)
        #expect(try await send(clock.pacer, service.fetch) == 200)
        #expect(service.sent == 2)
        #expect(clock.sleeps == [.seconds(30)])
    }

    @Test func refusalsInARowDoubleTheHoldUntilTheRequestFails() async throws {
        let clock = SteppingClock()
        let service = Service(Self.refusal())
        await #expect(throws: Web.Failure.http(503)) { try await send(clock.pacer, service.fetch) }
        #expect(clock.sleeps == [2, 4, 8, 16, 32].map { Duration.seconds($0) })
        #expect(service.sent == 6)
    }

    @Test func aLongHoldSendsNothing() async throws {
        let pacer = SteppingClock().pacer
        let service = Service(Self.refusal(retryAfter: 120), Self.ok)
        await #expect(throws: Web.Failure.http(503)) { try await send(pacer, service.fetch) }
        await #expect(throws: Web.Failure.http(429)) { try await send(pacer, service.fetch) }
        #expect(service.sent == 1)
        #expect(await pacer.hold == .seconds(120))
        #expect(await pacer.hold == .seconds(120))
    }

    /// The header comes from the network.
    @Test(arguments: [(Double.infinity, 3600), (-5, 2), (.nan, 2)])
    func aStrangeRetryAfterCannotStopTheApp(retryAfter: Double, seconds: Int) async throws {
        let clock = SteppingClock()
        let service = Service(Self.refusal(retryAfter: retryAfter), Self.ok)
        let pacer = clock.pacer
        if seconds > 60 {
            await #expect(throws: Web.Failure.http(503)) { try await send(pacer, service.fetch) }
            #expect(await pacer.hold == .seconds(seconds))
        } else {
            #expect(try await send(pacer, service.fetch) == 200)
            #expect(clock.sleeps == [.seconds(seconds)])
        }
    }

    @Test func cancellationDuringTheHoldCallbackDiscardsTheAnswer() async {
        let hold = HeldSleep()
        let pacer = SteppingClock().pacer
        let task = Task {
            try await pacer.send(
                Self.request, isThrottle: { _ in false }, fetch: { _ in Self.ok },
                onHold: { _ in await hold.sleep(.seconds(1)) })
        }
        #expect(await hold.next() == 1)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    /// Two running requests get the same throttle. It counts once.
    @Test(.timeLimit(.minutes(1))) func oneThrottleOfTwoRequestsHoldsOnce() async throws {
        let clock = SteppingClock()
        let pacer = clock.pacer
        let sent = Mutex(0)
        let fetch: Web.Fetch = { _ in
            let number = sent.withLock { count in
                count += 1
                return count
            }
            guard number <= 2 else { return Self.ok }
            while sent.withLock({ $0 }) < 2 { try await Task.sleep(for: .milliseconds(5)) }
            return Self.refusal(429)
        }
        async let first = send(pacer, fetch)
        async let second = send(pacer, fetch)
        let statuses = try await [first, second]
        #expect(statuses == [200, 200])
        #expect(clock.sleeps.allSatisfy { $0 <= .seconds(5) })
    }
}
