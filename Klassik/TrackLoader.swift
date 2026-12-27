import Foundation
import KlassikEngine

/// Loads whole tracks and publishes their temporary files through TrackFiles.
@MainActor final class TrackLoader {
    private let files: TrackFiles
    private let load: TrackStore.Fetch?
    private let background: TrackStore.BackgroundLoad?
    private var incoming: [String: DownloadProgress] = [:]

    init(files: TrackFiles, load: TrackStore.Fetch?, background: TrackStore.BackgroundLoad?) {
        self.files = files
        self.load = load
        self.background = background
    }

    func progress(for songID: String) -> DownloadProgress.Bytes? { incoming[songID]?.snapshot(songID) }

    func fetch(
        _ song: Song, to target: URL, client: any ServerPort, session: BackgroundSessionState = .init(),
        networkAllowed: @MainActor () -> Bool
    ) async throws {
        guard networkAllowed() else { throw TrackStore.Failure.offline }
        let temporary: URL
        if let background, !session.failed {
            do {
                temporary = try await background(song, client)
            } catch {
                // The system session ends a transfer at once on some devices and servers, while the app's own
                // session loads the same URL. A server answer and a cancel are no session fault.
                if Task.isCancelled || error.isCancellation || error is SubsonicError { throw error }
                DownloadFailure.record(error, song: song.id)
                session.failed = true
                temporary = try await reload(song, client, networkAllowed: networkAllowed)
            }
        } else {
            temporary = try await reload(song, client, networkAllowed: networkAllowed)
        }
        try files.publish(temporary, to: target)
    }

    /// A fresh session gives one lost-connection retry a separate connection pool.
    private func reload(
        _ song: Song, _ client: any ServerPort, networkAllowed: @MainActor () -> Bool
    ) async throws -> URL {
        do {
            return try await loadTrack(song, client, networkAllowed: networkAllowed)
        } catch let error as URLError where error.code == .networkConnectionLost {
            try Task.checkCancellation()
            DownloadFailure.record(error, song: song.id)
            return try await loadTrack(song, client, networkAllowed: networkAllowed)
        }
    }

    private func loadTrack(
        _ song: Song, _ client: any ServerPort, networkAllowed: @MainActor () -> Bool
    ) async throws -> URL {
        guard networkAllowed() else { throw TrackStore.Failure.offline }
        if let load { return try await load(song, client) }
        let meter = DownloadProgress(songID: song.id)
        incoming[song.id] = meter
        let session = URLSession(configuration: .ephemeral)
        defer {
            session.finishTasksAndInvalidate()
            if incoming[song.id] === meter { incoming[song.id] = nil }
        }
        let (temporary, response) = try await session.download(
            from: client.streamURL(songID: song.id), delegate: meter)
        if let refusal = SubsonicError.refusal(of: response) { throw refusal }
        return temporary
    }
}

/// Whether the system background session failed for one download. The rest of that download loads in the app's own
/// session, so each track does not wait for a transfer that fails again.
@MainActor final class BackgroundSessionState {
    var failed = false
}
