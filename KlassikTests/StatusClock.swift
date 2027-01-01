import Foundation
import Testing

/// A clock for the status timers. A test advances it without waiting for wall time.
@MainActor
final class StatusClock {
    private var now = Duration.zero
    private var waits: [(due: Duration, continuation: CheckedContinuation<Void, Never>)] = []
    private(set) var started = 0

    func sleep(for duration: Duration) async throws {
        try Task.checkCancellation()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waits.append((now + duration, continuation))
            started += 1
        }
        try Task.checkCancellation()
    }

    func waitForSleep(_ count: Int) async {
        for _ in 0..<1000 {
            if started >= count { return }
            await Task.yield()
        }
        Issue.record("The status timer did not start")
    }

    func advance(by duration: Duration) async {
        now += duration
        let ready = waits.filter { $0.due <= now }
        waits.removeAll { $0.due <= now }
        for wait in ready { wait.continuation.resume() }
        for _ in 0..<1000 { await Task.yield() }
    }

    func finish() {
        for wait in waits { wait.continuation.resume() }
        waits.removeAll()
    }
}
