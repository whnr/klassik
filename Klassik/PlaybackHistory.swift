import Foundation

/// The standard queue has movement IDs, but no recording or album boundaries.
struct ServerPlayQueue: Decodable, Sendable {
    var current: String?
    var position: Int64?
    var entry: [Song]?
    var changed: String?

    var changedAt: Date? { changed.flatMap(BackupCoding.date) }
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

    private struct Scrobble: Codable, Equatable {
        var token = UUID()
        var song: String
        var started: Date
        var sent: Bool?
        var observedCount: Int?
        var expectedCount: Int?
        var displayed: Date?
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
        // A copy from a build without a save date can still restore an empty server queue.
        var savedAt: Date?

        var ids: [String] { items.flatMap(\.recording.songs).map(\.id) }
    }

    /// Keep 1,000 plays. Give unsent events priority when storage fills.
    static let scrobbleLimit = 1000

    private var retired = false
    private var pending: [Scrobble]
    private var placeKey: String { server.listeningDataKey + ".place" }
    private static let pendingSuffix = ".pending"
    private var queueWriteKey: String { server.listeningDataKey + Self.pendingSuffix }
    private var scrobblesKey: String { server.listeningDataKey + ".scrobbles" }
    var server: any ServerPort
    private let defaults: UserDefaults
    private let now: () -> Date
    private var queueTrouble: ServerTrouble?
    private var scrobbleTrouble: ServerTrouble?
    private var writes: Task<Void, Never>?
    private var sending: [UUID: Task<Void, Never>] = [:]
    private var queuedTokens: Set<UUID> = []
    private var listen: Listen?
    var onPlay: ((String) -> Void)?
    var playContext: ((String) -> (song: Song?, latest: Date?))?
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
        guard !retired else { return }
        let current =
            items.first?.recording.songs.indices.contains(movement) == true
            ? items.first?.recording.songs[movement].id : nil
        let milliseconds = Int64(max(0, position) * 1000)
        let place = QueuePlace(current: current, position: milliseconds)
        if server.keepsQueue {
            let write = QueueWrite(items: items, place: place, savedAt: now())
            do {
                // The write must survive termination during a server request.
                defaults.set(try JSONEncoder().encode(write), forKey: queueWriteKey)
            } catch {
                // A failed encoding must not leave an older queue to send on the next launch.
                defaults.removeObject(forKey: queueWriteKey)
            }
            sendQueue(write)
        } else {
            // Two plain values always encode.
            if let data = try? JSONEncoder().encode(place) { defaults.set(data, forKey: placeKey) }
        }
        // The server or the pending copy can restore the queue if this copy fails to encode.
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: server.listeningDataKey) }
    }

    private func sendQueue(_ write: QueueWrite) {
        guard !retired, queuedTokens.insert(write.token).inserted else { return }
        let key = queueWriteKey
        enqueue(.queue) { [self, server] in
            defer { queuedTokens.remove(write.token) }
            try await server.savePlayQueue(
                ids: write.ids, current: write.place.current, position: write.place.position)
            if !retired, pendingQueue(at: key)?.token == write.token {
                defaults.removeObject(forKey: key)
            }
        }
    }

    private func pendingQueue(at key: String) -> QueueWrite? {
        // An unreadable copy cannot be sent; the server still holds its own queue.
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(QueueWrite.self, from: $0) }
    }

    private var pendingQueue: QueueWrite? { pendingQueue(at: queueWriteKey) }

    var hasPendingQueue: Bool { pendingQueue != nil }

    static func resetPendingQueues(in defaults: UserDefaults) {
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix(SubsonicClient.listeningDataKeyPrefix) && key.hasSuffix(pendingSuffix) {
            defaults.removeObject(forKey: key)
        }
    }

    static func unsentPlayCount(in defaults: UserDefaults) -> (count: Int, incomplete: Bool) {
        var count = 0
        var incomplete = false
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix(SubsonicClient.listeningDataKeyPrefix) && key.hasSuffix(".scrobbles") {
            if let data = defaults.data(forKey: key),
                let plays = try? JSONDecoder().decode([Scrobble].self, from: data)
            {
                count += plays.filter { $0.sent != true }.count
            } else {
                // The dialog reports that the unreadable file or setting cannot be counted.
                incomplete = true
            }
        }
        return (count, incomplete)
    }

    func retire() {
        retired = true
        for task in sending.values { task.cancel() }
        listen = nil
    }

    func retryQueue() async {
        guard !retired, server.keepsQueue, let pending = pendingQueue, !queuedTokens.contains(pending.token)
        else { return }
        // A read failure leaves the pending copy available to retry.
        _ = try? await readQueue()
    }

    /// The empty queue has no reliable change date on Navidrome.
    private func readQueue() async throws -> ServerPlayQueue? {
        guard !retired else { throw CancellationError() }
        let before = pendingQueue
        let saved: ServerPlayQueue?
        do {
            saved = try await server.getPlayQueue()
        } catch {
            guard !retired, let before, pendingQueue?.token == before.token else { throw error }
            if let failure = ServerTrouble(error) {
                queueTrouble = failure
                trouble = ServerTrouble.worst([scrobbleTrouble, queueTrouble])
            }
            sendQueue(before)
            return deviceQueue(before)
        }
        guard !retired else { throw CancellationError() }
        guard let before, pendingQueue?.token == before.token else { return saved }
        let ids = saved?.entry?.map(\.id) ?? []
        let samePlace = saved?.current == before.place.current && (saved?.position ?? 0) == before.place.position
        let equal = ids == before.ids && (ids.isEmpty || samePlace)
        let newer = !ids.isEmpty && (saved?.changedAt ?? .distantPast) > (before.savedAt ?? .distantPast)
        if equal || newer {
            defaults.removeObject(forKey: queueWriteKey)
            queueTrouble = nil
            trouble = ServerTrouble.worst([scrobbleTrouble, queueTrouble])
            return saved
        }
        sendQueue(before)
        return deviceQueue(before)
    }

    private func deviceQueue(_ pending: QueueWrite) -> ServerPlayQueue {
        ServerPlayQueue(
            current: pending.place.current, position: pending.place.position,
            entry: pending.items.flatMap(\.recording.songs))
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
        // The server can restore a queue without the local item boundaries.
        let local =
            (server.keepsQueue ? pendingQueue?.items : nil)
            ?? defaults.data(forKey: server.listeningDataKey)
            .flatMap { try? JSONDecoder().decode([QueueItem].self, from: $0) }
        let kept = try await server.keepsQueue ? readQueue() : deviceQueue(local)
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
        guard !retired, item.recording.songs.indices.contains(movement) else { return }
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
            let song = item.recording.songs[movement]
            let context = playContext?(song.id)
            let count = (context?.song ?? song).playCount ?? 0
            let latest = max(
                context?.latest ?? song.lastPlayed ?? .distantPast,
                pending.map { $0.displayed ?? $0.started }.max() ?? .distantPast)
            // The local order follows the threshold, even if the server clock is ahead.
            // Send the original start time to the server.
            let displayed = max(now(), latest.addingTimeInterval(0.002))
            pending.append(
                Scrobble(song: song.id, started: started, observedCount: count, displayed: displayed))
            persistScrobbles()
            onPlay?(song.id)
            retryScrobbles()
        }
    }

    func endListening() { listen = nil }

    func flush() async { await writes?.value }

    private enum Write { case queue, scrobble }

    private func persistScrobbles() {
        guard !retired else { return }
        while pending.count > Self.scrobbleLimit {
            pending.remove(at: pending.firstIndex { $0.sent == true } ?? 0)
        }
        if let data = try? JSONEncoder().encode(pending) { defaults.set(data, forKey: scrobblesKey) }
    }

    /// Keep a submitted play until the library has read it. The write acknowledgement alone says nothing about
    /// a snapshot that was already on its way.
    func confirmPlays(in songs: [Song]) {
        guard !pending.isEmpty else { return }
        let snapshot = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let before = pending
        pending.removeAll { event in
            guard let song = snapshot[event.song] else { return false }
            return Self.includes(event, in: song)
        }
        for position in pending.indices where pending[position].sent != true {
            guard let count = snapshot[pending[position].song]?.playCount,
                count > (pending[position].observedCount ?? 0)
            else { continue }
            pending[position].observedCount = count
        }
        if pending != before { persistScrobbles() }
    }

    private static func includes(_ event: Scrobble, in song: Song) -> Bool {
        guard let count = song.playCount, count > 0 else { return false }
        if let expected = event.expectedCount {
            guard count >= expected else { return false }
            if event.sent == true { return true }
            // A write with no response needs evidence of its own timestamp as well as an increased count.
            guard let played = song.lastPlayed else { return false }
            let scale = song.played?.contains(".") == true ? 1000.0 : 1.0
            let received = (played.timeIntervalSince1970 * scale).rounded()
            let submitted = floor(event.started.timeIntervalSince1970 * scale)
            return received == submitted
        }
        // Events from older builds have no count watermark.
        guard event.sent == true, let played = song.lastPlayed else { return false }
        return played >= Date(timeIntervalSince1970: floor(event.started.timeIntervalSince1970))
    }

    /// Add each play that the server snapshot has yet to confirm.
    func projectedPlays(over songs: [Song]) -> [Song] {
        guard !pending.isEmpty else { return [] }
        let events = Dictionary(grouping: pending, by: \.song)
        return songs.compactMap { song in
            guard let own = events[song.id] else { return nil }
            let newer = own.filter { !Self.includes($0, in: song) }
            guard let newest = newer.map({ $0.displayed ?? $0.started }).max() else { return nil }
            var changed = song
            changed.playCount = (song.playCount ?? 0) + newer.count
            if newest > (song.lastPlayed ?? .distantPast) {
                changed.played = Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(newest)
            }
            return changed
        }
    }

    /// Plays are events: two listens to the same movement must remain two submissions.
    func retryScrobbles() {
        enqueue(.scrobble) { [self] in
            var failure: (any Error)?
            var waiting = Set<String>()
            for event in pending where event.sent != true {
                guard !retired, !Task.isCancelled else { return }
                // A later play of this movement needs the count of its earlier submission.
                guard !waiting.contains(event.song) else { continue }
                do {
                    try await submit(event)
                } catch {
                    waiting.insert(event.song)
                    failure = error
                }
            }
            if let failure { throw failure }
        }
    }

    private func submit(_ event: Scrobble) async throws {
        guard pending.contains(where: { $0.token == event.token && $0.sent != true }) else { return }
        let context = playContext?(event.song)
        var count = max(event.observedCount ?? 0, context?.song?.playCount ?? 0)
        if event.expectedCount != nil || event.observedCount == nil {
            // An earlier attempt may have reached the server. An old event lacks its original count.
            if let song = try await server.song(event.song) {
                if Self.includes(event, in: song) {
                    markSent(event.token)
                    return
                }
                count = max(count, song.playCount ?? 0)
            }
        }
        guard !retired, !Task.isCancelled,
            let position = pending.firstIndex(where: { $0.token == event.token && $0.sent != true })
        else { return }
        let acknowledged =
            pending.filter { $0.song == event.song && $0.sent == true }
            .compactMap(\.expectedCount).max() ?? 0
        pending[position].expectedCount = max(count, acknowledged) + 1
        persistScrobbles()
        try await server.scrobble(id: event.song, time: event.started)
        markSent(event.token)
    }

    private func markSent(_ token: UUID) {
        guard !retired, let position = pending.firstIndex(where: { $0.token == token }) else { return }
        pending[position].sent = true
        let event = pending[position]
        persistScrobbles()
        let context = playContext?(event.song)
        if let song = context?.song, Self.includes(event, in: song) {
            onPlay?(event.song)
        }
    }

    /// OpenSubsonic has no submission receipt. A write that is still in flight at the next read can be ambiguous.
    private func enqueue(_ kind: Write, _ operation: @escaping @MainActor () async throws -> Void) {
        guard !retired else { return }
        let previous = writes
        let id = UUID()
        let task = Task { [weak self] in
            defer { self?.sending[id] = nil }
            await previous?.value
            guard let self, !self.retired, !Task.isCancelled else { return }
            var failure: ServerTrouble?
            do {
                try await operation()
            } catch {
                // A cancelled write says nothing about the server, so the last known trouble stays.
                guard let trouble = ServerTrouble(error) else { return }
                failure = trouble
            }
            guard !self.retired else { return }
            switch kind {
            case .queue: queueTrouble = failure
            case .scrobble: scrobbleTrouble = failure
            }
            trouble = ServerTrouble.worst([scrobbleTrouble, queueTrouble])
        }
        sending[id] = task
        writes = task
    }
}
