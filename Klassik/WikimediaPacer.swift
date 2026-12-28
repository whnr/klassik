import Foundation

/// Paces the person requests to Wikimedia sites by Wikimedia's rules (ADR 0042). It spaces requests to 200 a
/// minute, the limit for a client with a compliant User-Agent. After a throttle it holds every request back.
actor WikimediaPacer {
    static let shared = WikimediaPacer()
    /// 60 seconds over 200 requests.
    static let interval = Duration.milliseconds(300)
    /// Wikimedia asks for at least 5 seconds after a lag error, and after a throttle without Retry-After.
    static let minimumWait = 5.0
    /// A request that would wait longer fails at once, and the caller backs off on its own scale. The hold
    /// stays: no request goes before it ends.
    static let longestWait = 60.0
    /// The longest hold a Retry-After can set. The header comes from the network, and `Duration.seconds`
    /// traps on a value that is not finite or too large.
    static let longestHold = 3600.0

    private let interval: Duration
    private let sleep: @Sendable (Duration) async -> Void
    private let now: @Sendable () -> ContinuousClock.Instant
    private var next: ContinuousClock.Instant
    private var throttles = 0
    private var throttleGeneration = 0
    private var active = 0
    private(set) var waiting: [Waiter] = []

    /// Where a request waits for one of the three places.
    enum Order {
        case first
        /// Behind every waiting request of the order `first`.
        case last
    }

    struct Waiter {
        var order: Order
        var continuation: CheckedContinuation<Void, Never>
    }

    /// At most three requests may be in flight, including page and picture requests.
    func send(_ request: URLRequest, order: Order = .first, fetch: Web.Fetch) async throws -> Web.Response {
        if active < 3 {
            active += 1
        } else {
            // The request that ends hands its place over, so `active` stays.
            await withCheckedContinuation { waiting.append(Waiter(order: order, continuation: $0)) }
        }
        defer { leave() }
        while true {
            try Task.checkCancellation()
            guard let generation = await turn() else {
                try Task.checkCancellation()
                throw Web.Failure.http(429)
            }
            try Task.checkCancellation()
            guard generation == throttleGeneration else { continue }
            let response = try await fetch(request)
            guard PersonFactsService.isThrottle(response) else {
                if generation == throttleGeneration { succeeded() }
                try Task.checkCancellation()
                return response
            }
            guard throttled(retryAfter: response.retryAfter, sentIn: generation) != nil else {
                throw Web.Failure.http(response.status == 200 ? 503 : response.status)
            }
        }
    }

    init(
        interval: Duration = WikimediaPacer.interval,
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.interval = interval
        self.sleep = sleep
        self.now = now
        self.next = now()
    }

    private func leave() {
        guard !waiting.isEmpty else {
            active -= 1
            return
        }
        waiting.remove(at: waiting.firstIndex { $0.order == .first } ?? 0).continuation.resume()
    }

    /// Waits for the request's turn. Returns nil, and takes no turn, when a throttle holds requests back
    /// for longer than `longestWait`.
    private func turn() async -> Int? {
        while !Task.isCancelled {
            let generation = throttleGeneration
            let start = max(next, now())
            let delay = start - now()
            guard delay <= .seconds(Self.longestWait) else { return nil }
            next = start + interval
            if delay > .zero { await sleep(delay) }
            if generation == throttleGeneration { return generation }
        }
        return nil
    }

    /// The seconds until a throttle lets the next request go, or 0.
    var hold: Double {
        let (seconds, attoseconds) = (next - now()).components
        return max(0, Double(seconds) + Double(attoseconds) / 1e18)
    }

    /// Records a throttle and holds every request back for its wait. Returns the wait in seconds, or nil when
    /// the wait is longer than `longestWait` and the request must fail.
    /// The wait is Retry-After, at least 5 seconds, and doubles for each throttle in a row.
    /// A Retry-After that is not a number or is negative counts as absent. One above `longestHold` is cut to it.
    /// Requests that ran together can all get the same throttle. Only the first answer doubles the wait. A later
    /// one can make the hold longer with its own Retry-After.
    private func throttled(retryAfter: Double?, sentIn generation: Int) -> Double? {
        let header = retryAfter.flatMap { $0.isNaN ? nil : min(max($0, 0), Self.longestHold) } ?? 0
        guard generation == throttleGeneration else {
            let wait = max(header, Self.minimumWait)
            let end = now() + .seconds(wait)
            if end > next {
                next = end
                throttleGeneration += 1
            }
            return wait <= Self.longestWait ? wait : nil
        }
        throttles += 1
        throttleGeneration += 1
        let wait = max(header, Self.minimumWait * Double(1 << min(throttles - 1, 10)))
        next = max(next, now() + .seconds(wait))
        guard wait <= Self.longestWait else {
            throttles = 0
            return nil
        }
        return wait
    }

    private func succeeded() {
        throttles = 0
    }
}
