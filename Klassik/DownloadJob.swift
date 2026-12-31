import Foundation
import KlassikEngine

/// Brings every track of one recording into Downloads: from the cache, from a transfer that playback shares, or from
/// the server.
@MainActor final class DownloadJob {
    /// How many tracks of one recording load at the same time. One transfer rarely fills the link.
    static let parallelLoads = 4

    let recording: WorkIndex.Recording
    /// The work of this download. A cancelled one still releases its files, so the job stays until it ends.
    private var task: Task<Void, Never>?
    /// Starts the same download again after this one released its files.
    private var restart: (@MainActor () -> Void)?
    /// The loads that run ahead of the track that the job waits for, by song ID.
    private var loads: [String: Task<Void, any Error>] = [:]
    /// The first failure of those loads.
    private var failure: (any Error)?
    private let files: TrackFiles
    private let load: @MainActor (Song, URL) async throws -> Void
    private let sharesTransfer: @MainActor (Song) -> Bool
    private let transfer: @MainActor (Song) -> TrackTransfer

    /// `load` puts a track from the server at a place. `transfer` gives the transfer of a track for which
    /// `sharesTransfer` is true.
    init(
        recording: WorkIndex.Recording, files: TrackFiles, load: @escaping @MainActor (Song, URL) async throws -> Void,
        sharesTransfer: @escaping @MainActor (Song) -> Bool, transfer: @escaping @MainActor (Song) -> TrackTransfer
    ) {
        self.recording = recording
        self.files = files
        self.load = load
        self.sharesTransfer = sharesTransfer
        self.transfer = transfer
    }

    var isCancelled: Bool { task?.isCancelled ?? false }

    var canRestart: Bool { isCancelled && restart == nil }

    func start(
        kept: @escaping @MainActor () -> Void,
        arrived: @escaping @MainActor (Song) -> Void,
        finished: @escaping @MainActor (Result<Void, any Error>) -> Void
    ) {
        task = Task {
            do {
                try await loadTracks(kept: kept, arrived: arrived)
                finished(.success(()))
            } catch {
                finished(.failure(error))
            }
            let next = restart
            restart = nil
            task = nil
            next?()
        }
    }

    func requestRestart(_ run: @escaping @MainActor () -> Void) {
        restart = run
    }

    func load(for songID: String) -> Task<Void, any Error>? { loads[songID] }

    func cancel() {
        restart = nil
        cancelLoads()
        task?.cancel()
    }

    func finishCancellation() async {
        let running = task
        let loading = Array(loads.values)
        cancel()
        await running?.value
        for load in loading { _ = await load.result }
    }

    /// Ends when Downloads holds every track. `arrived` hears of each one in the order of the recording.
    private func loadTracks(kept: @MainActor () -> Void, arrived: @MainActor (Song) -> Void) async throws {
        defer { cancelLoads() }
        do {
            try Task.checkCancellation()
            // Keep local tracks even when an earlier missing track cannot reach the server.
            for song in recording.songs { try files.keep(song) }
            kept()
            for (index, song) in recording.songs.enumerated() {
                try Task.checkCancellation()
                // The first track runs alone, so a system session that fails is known before the others start.
                if index > 0 { loadAhead(from: index) }
                // The load stays listed while the loop waits, so that read-ahead of this track waits for it too.
                if let running = loads[song.id] {
                    // Waiting does not pass a cancel on to the load, so the handler does.
                    try await withTaskCancellationHandler {
                        try await running.value
                    } onCancel: {
                        running.cancel()
                    }
                    loads[song.id] = nil
                }
                if try !files.keep(song), sharesTransfer(song) {
                    // The download reuses the bytes that playback or read-ahead already loads. A wrapped rolling
                    // window lacks discarded bytes, so that track then loads whole below.
                    let shared = transfer(song)
                    if shared.promote() { _ = try await shared.finished() }
                    try Task.checkCancellation()
                }
                // Another recording can publish this shared track while the transfer wait suspends.
                if try !files.keep(song) { try await load(song, files.downloaded(song)) }
                try Task.checkCancellation()
                arrived(song)
            }
        } catch {
            // The first real failure is the one shown; the siblings only end because of it.
            throw failure ?? error
        }
    }

    private func loadAhead(from index: Int) {
        for song in recording.songs[index...].prefix(Self.parallelLoads)
        where loads[song.id] == nil && needsOwnLoad(song) {
            loads[song.id] = Task {
                // Playback or read-ahead can open a transfer before this load runs; the loop then shares it.
                guard needsOwnLoad(song) else { return }
                do {
                    try await load(song, files.downloaded(song))
                } catch {
                    if failure == nil, !error.isCancellation { failure = error }
                    // A failed track ends the download, so the other loads stop at once instead of filling Downloads.
                    cancelLoads()
                    throw error
                }
            }
        }
    }

    /// Whether a track has no file and no transfer to share, so the job loads it from the server.
    private func needsOwnLoad(_ song: Song) -> Bool { files.complete(song) == nil && !sharesTransfer(song) }

    private func cancelLoads() { for load in loads.values { load.cancel() } }
}
