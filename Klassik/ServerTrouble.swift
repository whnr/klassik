import Foundation
import KlassikEngine

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Why changes of the listener wait on the device. Each kind of change keeps its own.
enum ServerTrouble: Equatable, Sendable {
    /// No answer: no connection, or the server is down.
    case unreachable
    /// The server answered and did not take a change.
    case refused

    /// What an error says about the server. Nil when it says nothing: the device failed, the app cancelled the
    /// request, or the sample server must not get it. A policy that forbids the network counts as no answer. So does a
    /// Wi-Fi login page, because it answers in place of the server.
    init?(_ error: any Error) {
        if error.isCancellation || error.isFullDevice || error is SampleServer.Refusal { return nil }
        switch error {
        case SubsonicError.notSubsonic, TrackStore.Failure.offline: self = .unreachable
        case is SubsonicError: self = .refused
        default:
            guard let failure = TransferFailureMapper().serverFailure(for: error) else { return nil }
            self = ServerTrouble(engine: failure)
        }
    }

    init(engine failure: PlaybackServerFailure) {
        switch failure {
        case .unreachable: self = .unreachable
        case .refused: self = .refused
        }
    }

    /// The trouble of several kinds of change together: no answer wins over a refusal.
    static func worst(_ troubles: [ServerTrouble?]) -> ServerTrouble? {
        if troubles.contains(.unreachable) { return .unreachable }
        return troubles.contains(.refused) ? .refused : nil
    }

    /// The quiet status of Server Connection. Without an answer it is nil: the offline line names that cause (ADR 0061).
    var status: String? {
        switch self {
        case .unreachable: nil
        case .refused: L("The server did not take some changes. They wait on this iPhone.")
        }
    }
}

extension Error {
    /// True when the app ended the request. URLSession ends a cancelled wait with URLError.cancelled, not
    /// CancellationError.
    var isCancellation: Bool { self is CancellationError || (self as? URLError)?.code == .cancelled }

    /// True when the device had no room for a file. A shared transfer, URLSession and FileManager each name it their
    /// own way, and the system can wrap the cause in another error.
    var isFullDevice: Bool {
        if self as? TrackTransfer.Failure == .storage { return true }
        let error = self as NSError
        switch (error.domain, error.code) {
        case (NSPOSIXErrorDomain, Int(ENOSPC)): return true
        case (NSCocoaErrorDomain, CocoaError.Code.fileWriteOutOfSpace.rawValue): return true
        // URLSession can report a failed write of a download without its cause. The file is open by then, so missing
        // room is the likely cause.
        case (NSURLErrorDomain, URLError.Code.cannotWriteToFile.rawValue): return true
        default: return (error.userInfo[NSUnderlyingErrorKey] as? any Error)?.isFullDevice ?? false
        }
    }
}
