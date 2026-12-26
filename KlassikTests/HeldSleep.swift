import Synchronization

/// The clock of a pass under test: a sleep ends only when the test ends it, or with its task.
final class HeldSleep: Sendable {
    private let asked: AsyncStream<Int>
    private let ask: AsyncStream<Int>.Continuation
    private let current = Mutex<AsyncStream<Void>.Continuation?>(nil)

    init() {
        (asked, ask) = AsyncStream.makeStream(of: Int.self)
    }

    func sleep(_ duration: Duration) async {
        let (turn, end) = AsyncStream.makeStream(of: Void.self)
        current.withLock { $0 = end }
        ask.yield(Int(duration.components.seconds))
        for await _ in turn {}
    }

    /// The seconds of the next sleep, as soon as the pass asks for it.
    func next() async -> Int? {
        var sleeps = asked.makeAsyncIterator()
        return await sleeps.next()
    }

    /// Ends the sleep that runs.
    func end() {
        current.withLock { $0 }?.finish()
    }
}
