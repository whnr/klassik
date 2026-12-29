import Synchronization

/// The clock of a pass under test: a sleep ends only when the test ends it, or with its task.
/// After `limit`, a sleep and a wait for a sleep end by themselves. A test whose sleep never comes fails, and the run
/// goes on. A time limit of the test is not enough: it does not cancel a task that the test started.
final class HeldSleep: Sendable {
    private let asked: AsyncStream<Int>
    private let ask: AsyncStream<Int>.Continuation
    private let current = Mutex<AsyncStream<Void>.Continuation?>(nil)
    private static let limit = Duration.seconds(30)

    init() {
        (asked, ask) = AsyncStream.makeStream(of: Int.self)
    }

    func sleep(_ duration: Duration) async {
        let (turn, end) = AsyncStream.makeStream(of: Void.self)
        current.withLock { $0 = end }
        ask.yield(Int(duration.components.seconds))
        let limit = Self.afterLimit { end.finish() }
        defer { limit.cancel() }
        for await _ in turn {}
    }

    /// The seconds of the next sleep, as soon as the pass asks for it. Nil when none came in time, also from then on.
    func next() async -> Int? {
        let limit = Self.afterLimit { [ask] in ask.finish() }
        defer { limit.cancel() }
        var sleeps = asked.makeAsyncIterator()
        return await sleeps.next()
    }

    /// Ends the sleep that runs.
    func end() {
        current.withLock { $0 }?.finish()
    }

    private static func afterLimit(_ end: @escaping @Sendable () -> Void) -> Task<Void, Never> {
        Task {
            do { try await Task.sleep(for: limit) } catch { return }
            end()
        }
    }
}
