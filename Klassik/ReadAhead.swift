import Foundation
import KlassikEngine

/// Prepares the tracks after the one that plays, in the order of the queue (ADR 0060).
@MainActor
final class ReadAhead {
    /// Where playback is in the queue, and what it may load.
    struct Place {
        var item: QueueItem
        var movement: Int
        var requestedSongID: String?
        var upNext: [QueueItem]
        /// The seconds until the audible track ends.
        var remaining: Double
        var wantsPlayback: Bool
        var mode: DataMode
        var server: any ServerPort

        var current: Song { item.recording.songs[movement] }
        /// The track that plays after the audible one, across a recording boundary.
        var next: Song? { plan(in: .constrained).first }

        func plan(in mode: DataMode) -> [Song] {
            ReadAhead.plan(item, movement: movement, upNext: upNext, mode: mode)
        }
    }

    /// Speculative bytes never compete with current playback below this much decoded audio (ADR 0060).
    static let competitionFloor = 2.0
    private static let poll = Duration.milliseconds(250)

    /// The place at this moment, or nil when nothing plays.
    var place: @MainActor () -> Place? = { nil }

    private let engine: any PlaybackEngine
    private let store: TrackStore
    private var task: Task<Void, Never>?
    /// The tracks that `task` prepares, so that an unchanged set keeps its work.
    private var planned: [String] = []
    /// When the latest load asked for sound. The time to first sound measures how long an opening takes.
    private var requested: ContinuousClock.Instant?
    /// The measured time from a request to the first sound of a streamed track, in seconds.
    private var openingSeconds = 2.0

    init(engine: any PlaybackEngine, store: TrackStore) {
        self.engine = engine
        self.store = store
    }

    /// Normal mode prepares the rest of the current work or album and all of the next queue item.
    /// A constrained mode prepares exactly the next audible track, also across a work boundary.
    nonisolated static func plan(_ item: QueueItem, movement: Int, upNext: [QueueItem], mode: DataMode) -> [Song] {
        let rest = Array(item.recording.songs.dropFirst(movement + 1))
        let next = upNext.first?.recording.songs ?? []
        switch mode {
        case .normal:
            // A queue item that repeats tracks of the current one prepares them once.
            var seen = Set(item.recording.songs.prefix(movement + 1).map(\.id))
            return (rest + next).filter { seen.insert($0.id).inserted }
        case .constrained: return Array((rest + next).prefix(1))
        case .offline: return []
        }
    }

    func soundRequested() {
        requested = .now
    }

    func soundStarted() {
        guard let requested else { return }
        self.requested = nil
        if let song = self.place()?.current, store.transfers[song.id] != nil {
            openingSeconds = requested.duration(to: .now) / .seconds(1)
        }
    }

    /// Prepares the tracks that ADR 0060 allows for the current place in the queue, and cancels the rest.
    /// The current track and the next audible one keep their transfers; a pause or offline mode starts no new one.
    func update() {
        let place = self.place()
        let preparing = place.flatMap { $0.wantsPlayback && $0.mode != .offline ? $0 : nil }
        let songs = preparing.map { $0.plan(in: $0.mode) } ?? []
        let ids = songs.map(\.id)
        store.follow(TrackStore.PlaybackPlan(playing: place?.current.id, next: preparing?.next?.id, later: Set(ids)))
        guard ids != planned else { return }
        task?.cancel()
        planned = ids
        guard let preparing, let opening = songs.first else { return }
        let store = store
        let server = preparing.server
        // Starting the current transfer here lets read-ahead yield to it before the engine asks for its bytes.
        let running = store.playbackTransfer(for: preparing.current, client: server)
        task = Task { [weak self] in
            do {
                if let running { try await self?.prepareOpening(opening, after: running, client: server) }
                for (index, song) in songs.enumerated() {
                    // The rest of the set waits for the current track's bytes.
                    if index > 0, let running { _ = try? await running.finished() }
                    try Task.checkCancellation()
                    _ = try await store.file(for: song, client: server)
                }
            } catch {
                // A failed read-ahead is not a playback error; playback asks for the track again.
            }
        }
    }

    /// The current track has priority. The next opening starts before the current transfer ends only when the
    /// current track would end before the opening is ready, and it waits while current playback has less than
    /// `competitionFloor` playable seconds: decoded audio plus arrived bytes that wait undecoded (ADR 0060).
    private func prepareOpening(_ opening: Song, after running: TrackTransfer, client: any ServerPort) async throws {
        func current() -> Bool { !running.snapshot.complete && store.transfers[running.songID] === running }
        func buffered() -> Double { engine.bufferedSeconds ?? 0 }
        while current() {
            if let place = self.place(), place.remaining <= openingSeconds + Self.competitionFloor,
                buffered() >= Self.competitionFloor
            {
                break
            }
            try await Task.sleep(for: Self.poll)
        }
        guard current(), !store.isOffline(opening) else { return }
        let transfer = store.transfer(for: opening, client: client)
        defer { transfer.hold(false) }
        // A shared transfer must keep running while the audible track or the decoder needs it.
        while current(), let place = self.place(), place.current.id != transfer.songID,
            place.requestedSongID != transfer.songID
        {
            transfer.hold(buffered() < Self.competitionFloor)
            try await Task.sleep(for: Self.poll)
        }
    }
}
