import Foundation
import Synchronization

/// Existing clients share the choice, so a queued change cannot bypass Stay Offline.
@MainActor
final class ServerAccess {
    private nonisolated let choice = Mutex(false)
    private(set) var trouble: ServerTrouble?
    var onTrouble: ((ServerTrouble?) -> Void)?

    var staysOffline: Bool {
        get { choice.withLock { $0 } }
        set { choice.withLock { $0 = newValue } }
    }

    nonisolated var allowsRequests: Bool { choice.withLock { !$0 } }

    func report(_ error: (any Error)? = nil) {
        if let error {
            guard !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            trouble = (error as? SubsonicError) == .notSubsonic ? .unreachable : ServerTrouble([error])
        } else {
            trouble = nil
        }
        onTrouble?(trouble)
    }
}
