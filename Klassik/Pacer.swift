import Foundation

/// Spaces requests to one service, so that all lookups together stay inside its rate limit. After a throttle all of
/// them wait, and the refused request goes out again.
actor Pacer {
    static let musicBrainz = Pacer(interval: 1.1)
    static let wikidata = Pacer(interval: 1.1)
    /// In a longer hold a request fails without being sent, and the pass waits for the end of the hold.
    static let longestWait = Duration.seconds(60)

    private let interval: Double
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @Sendable () -> ContinuousClock.Instant
    private var next: ContinuousClock.Instant
    private var heldUntil: ContinuousClock.Instant
    private var throttlesInARow = 0
    /// Changes with each hold. Requests that ran together can all get the same throttle, and only the first counts.
    private var generation = 0

    init(
        interval: Double,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.interval = interval
        self.sleep = sleep
        self.now = now
        next = now()
        heldUntil = now()
    }

    /// The time until the service takes requests again.
    var hold: Duration { max(.zero, heldUntil - now()) }

    /// `isThrottle` tells a refusal of the pace from a failure, because the services use the status 503 differently.
    func send(
        _ request: URLRequest, isThrottle: @Sendable (Web.Response) -> Bool, fetch: Web.Fetch
    ) async throws -> Web.Response {
        while true {
            let sentIn = try await turn()
            let answer = try await fetch(request)
            guard isThrottle(answer) else {
                if sentIn == generation { throttlesInARow = 0 }
                try Task.checkCancellation()
                return answer
            }
            holdBack(after: answer, sentIn: sentIn)
            guard hold <= Self.longestWait else {
                throttlesInARow = 0
                throw Web.Failure.http(answer.status)
            }
        }
    }

    /// Waits for the turn of one request and returns its generation.
    private func turn() async throws -> Int {
        while true {
            try Task.checkCancellation()
            guard hold <= Self.longestWait else { throw Web.Failure.http(429) }
            // Another request can take the turn or start a hold during the sleep.
            let time = now()
            let start = max(next, heldUntil)
            if start <= time {
                next = time + .seconds(interval)
                return generation
            }
            try await sleep(start - time)
        }
    }

    /// The hold is Retry-After, or 2 seconds after a 503 and 5 after a 429, doubled for each throttle in a row.
    private func holdBack(after answer: Web.Response, sentIn: Int) {
        if sentIn == generation {
            throttlesInARow += 1
            generation += 1
        }
        let shortest = answer.status == 503 ? 2.0 : 5.0
        let backOff = shortest * Double(1 << min(max(throttlesInARow - 1, 0), 10))
        // The header comes from the network, and `Duration.seconds` traps on a number that is not finite.
        let header = answer.retryAfter.flatMap { $0.isNaN ? nil : min($0, WikimediaPacer.longestHold) } ?? 0
        heldUntil = max(heldUntil, now() + .seconds(max(header, backOff)))
    }
}
