import Foundation

/// The standard queue has movement IDs, but no recording or album boundaries.
struct ServerPlayQueue: Decodable, Sendable {
    var current: String?
    var position: Int64?
    var entry: [Song]?
}

/// Keeps server writes in order and preserves the item boundaries that the standard queue cannot store.
@MainActor
final class PlaybackHistory {
    struct Restored {
        var items: [QueueItem]
        var movement: Int
        var position: Double
    }

    private struct Listen {
        var item: UUID
        var movement: Int
        var position: Double
        var heard = 0.0
        var submitted = false
        var started: Date?
    }

    private struct Scrobble: Codable {
        var token = UUID()
        var song: String
        var started: Date
    }

    /// Where a queue on the device stands, when the server keeps none.
    private struct QueuePlace: Codable {
        var current: String?
        var position: Int64
    }

    private struct QueueWrite: Codable {
        var token = UUID()
        var items: [QueueItem]
        var place: QueuePlace

        var ids: [String] { items.flatMap(\.recording.songs).map(\.id) }
    }

    /// Keep the newest 1,000 plays; discard the oldest events when offline storage fills.
    static let scrobbleLimit = 1000

    private var pending: [Scrobble]
    private var placeKey: String { server.listeningDataKey + ".place" }
    private var queueWriteKey: String { server.listeningDataKey + ".pending" }
    private var scrobblesKey: String { server.listeningDataKey + ".scrobbles" }
    var server: any ServerPort
    private let defaults: UserDefaults
    private let now: () -> Date
    private var queueTrouble: ServerTrouble?
    private var scrobbleTrouble: ServerTrouble?
    private var writes: Task<Void, Never>?
    private var listen: Listen?
    var onTrouble: ((ServerTrouble?) -> Void)?
    /// Why listening data waits on the device. Nil when the last write of each kind reached the server.
    private(set) var trouble: ServerTrouble? {
        didSet { onTrouble?(trouble) }
    }

    init(server: any ServerPort, defaults: UserDefaults, now: @escaping () -> Date = { .now }) {
        self.server = server
        self.defaults = defaults
        self.now = now
        pending =
            defaults.data(forKey: server.listeningDataKey + ".scrobbles")
            .flatMap { try? JSONDecoder().decode([Scrobble].self, from: $0) } ?? []
        persistScrobbles()
    }

    func save(items: [QueueItem], movement: Int, position: Double) {
        let current =
            items.first?.recording.songs.indices.contains(movement) == true
            ? items.first?.recording.songs[movement].id : nil
        let milliseconds = Int64(max(0, position) * 1000)
        let place = QueuePlace(current: current, position: milliseconds)
        if server.keepsQueue {
            let write = QueueWrite(items: items, place: place)
            // The write must survive termination during a server request.
            if let data = try? JSONEncoder().encode(write) { defaults.set(data, forKey: queueWriteKey) }
            sendQueue(write)
        } else {
            // Two plain values always encode.
            if let data = try? JSONEncoder().encode(place) { defaults.set(data, forKey: placeKey) }
        }
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: server.listeningDataKey) }
    }

    private func sendQueue(_ write: QueueWrite) {
        let key = queueWriteKey
        let itemsKey = server.listeningDataKey
        enqueue(.queue) { [server, defaults] in
            try await server.savePlayQueue(
                ids: write.ids, current: write.place.current, position: write.place.position)
            let pending = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(QueueWrite.self, from: $0) }
            if pending?.token == write.token {
                if let data = try? JSONEncoder().encode(write.items) { defaults.set(data, forKey: itemsKey) }
                defaults.removeObject(forKey: key)
            }
        }
    }

    private var pendingQueue: QueueWrite? {
        defaults.data(forKey: queueWriteKey).flatMap { try? JSONDecoder().decode(QueueWrite.self, from: $0) }
    }

    func retryQueue() async {
        guard server.keepsQueue, pendingQueue != nil else { return }
        await flush()
        guard let pendingQueue else { return }
        sendQueue(pendingQueue)
        await flush()
    }

    /// The queue that the device keeps in place of the server.
    private func deviceQueue(_ items: [QueueItem]?) -> ServerPlayQueue? {
        // Without a readable place there is no queue to restore, as on a server that holds none.
        guard let items, let data = defaults.data(forKey: placeKey),
            let place = try? JSONDecoder().decode(QueuePlace.self, from: data)
        else { return nil }
        let songs = items.flatMap(\.recording.songs)
        return ServerPlayQueue(current: place.current, position: place.position, entry: songs)
    }

    /// `album` finds a whole album of the library. Without it, a queue item cannot prove that it holds the album.
    func restore(album: @MainActor (String) -> WorkIndex.Album? = { _ in nil }) async throws -> Restored? {
        await retryQueue()
        let local: [QueueItem]?
        let kept: ServerPlayQueue?
        if server.keepsQueue, let pending = pendingQueue {
            local = pending.items
            let songs = pending.items.flatMap(\.recording.songs)
            kept = ServerPlayQueue(current: pending.place.current, position: pending.place.position, entry: songs)
        } else {
            local = defaults.data(forKey: server.listeningDataKey)
                .flatMap { try? JSONDecoder().decode([QueueItem].self, from: $0) }
            kept = try await server.keepsQueue ? server.getPlayQueue() : deviceQueue(local)
        }
        guard let saved = kept, let songs = saved.entry, !songs.isEmpty,
            let current = saved.current, let index = songs.firstIndex(where: { $0.id == current })
        else { return nil }
        var items: [QueueItem]
        if let local, local.flatMap(\.recording.songs).map(\.id) == songs.map(\.id) {
            items = local.map { item in
                guard !item.recording.isAlbum,
                    item.recording.songs.contains(where: { $0.composerName == Song.unknownComposer })
                else { return item }
                return Self.uncreditedItem(item.recording.songs, id: item.id, album: album) ?? item
            }
        } else {
            items = Self.group(songs, album: album)
        }
        var movement = index
        while let first = items.first, movement >= first.recording.songs.count {
            movement -= first.recording.songs.count
            items.removeFirst()
        }
        guard let first = items.first else { return nil }
        let duration = Double(first.recording.songs[movement].duration ?? 0)
        let seconds = max(0, Double(saved.position ?? 0) / 1000)
        return Restored(items: items, movement: movement, position: duration > 0 ? min(seconds, duration) : seconds)
    }

    /// Another client can save a flat queue. Adjacent movements of one work and album form one item.
    private static func group(_ songs: [Song], album: @MainActor (String) -> WorkIndex.Album?) -> [QueueItem] {
        var groups: [[Song]] = []
        for song in songs {
            if let last = groups.last?.last, last.albumKey == song.albumKey,
                WorkIndex.workKey(last) == WorkIndex.workKey(song)
            {
                groups[groups.count - 1].append(song)
            } else {
                groups.append([song])
            }
        }
        return groups.compactMap { songs in
            if songs.allSatisfy({ $0.composerName == Song.unknownComposer }) {
                return Self.uncreditedItem(songs, album: album)
            }
            guard var work = WorkIndex(songs: songs).composers.first?.works.first,
                var recording = work.recordings.first
            else { return nil }
            recording.songs = songs
            work.recordings = [recording]
            return QueueItem(work: work, recording: recording)
        }
    }

    /// The whole album, or the recording that some tracks without a composer form. A part must not carry the album's
    /// ID: the album page matches its rows to the playing item and its download by that ID.
    private static func uncreditedItem(
        _ songs: [Song], id: UUID = UUID(), album: @MainActor (String) -> WorkIndex.Album?
    ) -> QueueItem? {
        var work: WorkIndex.Work
        var recording: WorkIndex.Recording
        if let whole = songs.first.flatMap({ album($0.albumKey) }),
            Set(whole.tracks.map(\.id)).isSubset(of: songs.map(\.id))
        {
            (work, recording) = (whole.work, whole.recording)
        } else {
            let works = WorkIndex(songs: songs).albumOnlyWorks
            guard songs.allSatisfy({ $0.composerName == Song.unknownComposer }), works.count == 1,
                let part = works[0].recordings.first
            else { return nil }
            (work, recording) = (works[0], part)
        }
        // A saved queue owns its order and repeated tracks, even when the library order differs.
        recording.songs = songs
        work.recordings = [recording]
        return QueueItem(id: id, work: work, recording: recording)
    }

    /// A seek resets the position sample but keeps the time already heard in this movement.
    func begin(item: QueueItem, movement: Int, position: Double) {
        if listen?.item == item.id, listen?.movement == movement {
            listen?.position = position
        } else {
            listen = Listen(item: item.id, movement: movement, position: position)
        }
    }

    func hear(item: QueueItem, movement: Int, position: Double, duration: Double, enabled: Bool) {
        guard item.recording.songs.indices.contains(movement) else { return }
        if listen?.item != item.id || listen?.movement != movement {
            begin(item: item, movement: movement, position: 0)
        }
        guard var sample = listen else { return }
        let delta = max(0, position - sample.position)
        sample.position = position
        if delta > 0 {
            if sample.started == nil { sample.started = now() }
            if enabled { sample.heard += delta }
        }
        let threshold = min(duration / 2, 240)
        let submit = enabled && !sample.submitted && threshold > 0 && sample.heard >= threshold
        if submit { sample.submitted = true }
        listen = sample
        if submit, let started = sample.started {
            let id = item.recording.songs[movement].id
            pending.append(Scrobble(song: id, started: started))
            persistScrobbles()
            retryScrobbles()
        }
    }

    func endListening() { listen = nil }

    func flush() async { await writes?.value }

    private enum Write { case queue, scrobble }

    private func persistScrobbles() {
        if pending.count > Self.scrobbleLimit { pending.removeFirst(pending.count - Self.scrobbleLimit) }
        if let data = try? JSONEncoder().encode(pending) { defaults.set(data, forKey: scrobblesKey) }
    }

    /// Plays are events: two listens to the same movement must remain two submissions.
    func retryScrobbles() {
        enqueue(.scrobble) { [self] in
            var failure: (any Error)?
            for event in pending {
                do {
                    try await server.scrobble(id: event.song, time: event.started)
                    pending.removeAll { $0.token == event.token }
                    persistScrobbles()
                } catch {
                    failure = error
                }
            }
            if let failure { throw failure }
        }
    }

    /// OpenSubsonic has no submission receipt. A lost response can cause a duplicate on retry.
    private func enqueue(_ kind: Write, _ operation: @escaping @MainActor () async throws -> Void) {
        let previous = writes
        writes = Task { [weak self] in
            await previous?.value
            var failure: ServerTrouble?
            do {
                try await operation()
            } catch {
                // A cancelled write says nothing about the server, so the last known trouble stays.
                guard let trouble = ServerTrouble(error) else { return }
                failure = trouble
            }
            guard let self else { return }
            switch kind {
            case .queue: queueTrouble = failure
            case .scrobble: scrobbleTrouble = failure
            }
            trouble = ServerTrouble.worst([scrobbleTrouble, queueTrouble])
        }
    }
}
