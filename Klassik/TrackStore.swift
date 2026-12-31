import Foundation
import KlassikEngine
import Observation

/// Keeps track files on the device in two places. The cache holds what played and drops the oldest files when it
/// is full. A download stays until the listener removes it, and the cache limit does not count it.
@MainActor @Observable
final class TrackStore {
    /// A recording or an album that the listener downloaded.
    struct Download: Codable, Identifiable, Sendable, Hashable {
        var id: String
        var title: String
        var detail: String
        var songIDs: [String]
        var bytes: Int64
        var date: Date
    }

    /// Loads one track and returns the temporary file. A test replaces it, so no test needs a server.
    typealias Fetch = @MainActor (Song, any ServerPort) async throws -> URL
    /// Delivers the bytes of a transfer. Production starts its URLSession request; a test feeds bytes itself.
    typealias Transport = @MainActor (Song, any ServerPort, TrackTransfer) -> Void
    /// Loads one track of a download in a session that keeps running while the app is suspended.
    typealias BackgroundLoad = @MainActor (Song, any ServerPort) async throws -> URL

    /// A download that was asked for and did not end. It survives a relaunch, so the menu stays truthful.
    private struct Pending: Codable {
        var recording: WorkIndex.Recording
        var title: String
    }

    /// The tracks that playback needs on the device now, by song ID (ADR 0060).
    struct PlaybackPlan {
        /// The track that plays now. The Music limit interrupts it only after every other automatic byte.
        var playing: String?
        /// The next opening.
        var next: String?
        /// The rest of the preparation set.
        var later: Set<String> = []

        /// Eviction keeps the files of these tracks.
        var pinned: Set<String> { Set([playing, next].compactMap { $0 }) }
        /// The transfers of these tracks keep running.
        var wanted: Set<String> { pinned.union(later) }
    }

    /// The limit counts whole gigabytes, in the same decimal unit that the screen uses for every size.
    static let gigabyte: Int64 = 1_000_000_000
    static let limitRange = 1...50
    static let defaultLimit = 2 * gigabyte
    /// The encoded bytes that a track larger than the limit keeps on the device while it plays (ADR 0060).
    static let rollingWindow: Int64 = 64_000_000

    private(set) var downloads: [Download] = []
    /// The tracks that play without the server, downloaded or cached.
    private(set) var offline: Set<String> = []
    private(set) var cacheBytes: Int64 = 0
    private(set) var downloadBytes: Int64 = 0
    /// Share of a running download, by recording ID.
    private(set) var progress: [String: Double] = [:]
    /// The error text of a download that ended, by recording ID, until the next try. The menu shows it.
    private(set) var failures: [String: String] = [:]
    var networkAllowed = true
    enum Failure: LocalizedError {
        case offline

        var errorDescription: String? { L("This iPhone has no network for music now.") }
    }
    /// The downloads that run, by recording ID, also a cancelled one that still releases its files.
    @ObservationIgnored private var jobs: [String: DownloadJob] = [:]

    var cacheLimit: Int64 {
        didSet {
            defaults.set(cacheLimit, forKey: Setting.musicLimit.rawValue)
            budget.limit = cacheLimit
            evict()
        }
    }
    /// Counts every automatic audio byte under Music: complete files, partial files and open rolling windows.
    let budget: AudioStorageBudget

    private let files: TrackFiles
    @ObservationIgnored private var pending: [Pending] = []
    /// Nil in tests that need no background session: downloads then load through `load`.
    private let background: BackgroundLoad?
    private let defaults: UserDefaults
    private let loader: TrackLoader
    private let removeDownloadFile: @MainActor (URL) throws -> Void
    private let backgroundProgress: @MainActor (String, any ServerPort) -> DownloadProgress.Bytes?
    /// Nil when a test replaced the fetch: then every track loads whole.
    private let transport: Transport?
    /// The transfers in flight, by song ID. Playback, read-ahead and downloads share them (ADR 0060).
    @ObservationIgnored private(set) var transfers: [String: TrackTransfer] = [:]
    /// What playback needs now. `follow` replaces it.
    @ObservationIgnored private(set) var plan = PlaybackPlan()
    /// Clear Music calls it first, so that playback stops reading the files that it removes.
    @ObservationIgnored var willClearMusic: (@MainActor () -> Void)?
    /// Whole-file loads in flight, by song ID, so that playback and read-ahead share one.
    @ObservationIgnored private var fetches: [String: Task<URL, any Error>] = [:]
    @ObservationIgnored private var stopping: Task<Void, Never>?
    /// A track file is on the device: for playback when the flag is true, else for a download. Its embedded art
    /// is read then, never by a fetch of its own (ADR 0059).
    @ObservationIgnored var loaded: (@MainActor (Song, URL, Bool) -> Void)?

    init(
        cacheFolder: URL = .cachesDirectory.appending(path: "tracks"),
        downloadFolder: URL = .applicationSupportDirectory.appending(path: "downloads"),
        defaults: UserDefaults = .standard, fetch: Fetch? = nil, transport: Transport? = nil,
        background: BackgroundLoad? = nil,
        backgroundProgress: @escaping @MainActor (String, any ServerPort) -> DownloadProgress.Bytes? = { _, _ in nil },
        removeDownloadFile: @escaping @MainActor (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) {
        self.background = background
        self.removeDownloadFile = removeDownloadFile
        self.backgroundProgress = backgroundProgress
        if let transport {
            self.transport = transport
        } else if fetch == nil {
            self.transport = { _, _, transfer in transfer.start() }
        } else {
            self.transport = nil
        }
        let files = TrackFiles(cache: cacheFolder, downloads: downloadFolder)
        self.files = files
        loader = TrackLoader(files: files, load: fetch, background: background)
        self.defaults = defaults
        let limit = defaults.object(forKey: Setting.musicLimit.rawValue) as? Int64 ?? Self.defaultLimit
        cacheLimit = limit
        budget = AudioStorageBudget(limit: limit)
        // A damaged list must not stop the app. It then counts as empty, and the app log holds the failure.
        downloads = (try? JSONFile.read([Download].self, from: files.manifest)) ?? []
        // No transfer runs yet, so a partial file is left over from an earlier run.
        files.remove(from: cacheFolder) { $0.isPartial }
        rescan()
        pending = (try? JSONFile.read([Pending].self, from: files.pending)) ?? []
        // The menu shows a download that the last run did not finish as running, until `resumeDownloads` starts it.
        for item in pending where !isDownloaded(item.recording) { progress[item.recording.id] = 0 }
    }

    /// Starts pending downloads after a relaunch, on a new network path, or when the server answers again.
    func resumeDownloads(client: any ServerPort) {
        guard !retired, networkAllowed else { return }
        for item in pending {
            if isDownloaded(item.recording) {
                do { try forget(item.recording.id) } catch { report(error, for: item.recording.id) }
            } else if let job = jobs[item.recording.id] {
                // A cancelled job still holds its pending record during cleanup.
                guard !job.isCancelled else { continue }
                job.requestRestart { [weak self] in
                    self?.download(item.recording, title: item.title, client: client)
                }
            } else {
                download(item.recording, title: item.title, client: client)
            }
        }
    }

    // Both lists are written where the caller runs. A list and the release of its track files are one step: a cancel,
    // a removal or a sign-out between them would leave files without an owner.

    private var retired = false

    private func remember(_ item: Pending) throws {
        guard !retired else { throw CancellationError() }
        let changed = pending.filter { $0.recording.id != item.recording.id } + [item]
        try JSONFile.write(changed, to: files.pending)
        pending = changed
    }

    private func forget(_ id: String) throws {
        guard pending.contains(where: { $0.recording.id == id }) else { return }
        let changed = pending.filter { $0.recording.id != id }
        try JSONFile.write(changed, to: files.pending)
        pending = changed
    }

    func isOffline(_ song: Song) -> Bool { offline.contains(song.id) }

    func isOffline(_ recording: WorkIndex.Recording) -> Bool {
        !recording.songs.isEmpty && recording.songs.allSatisfy { offline.contains($0.id) }
    }

    /// True while a download task runs, also a cancelled one that still releases its files.
    var isRunning: Bool { !jobs.isEmpty }

    func isDownloaded(_ recording: WorkIndex.Recording) -> Bool {
        downloads.contains { $0.id == recording.id }
    }

    /// True while an explicit download owns the track's transfer, so automatic preparation never cancels it.
    func isDownloading(_ songID: String) -> Bool { downloading.contains(songID) }

    /// The tracks of every running download.
    private var downloading: Set<String> { Set(jobs.values.flatMap { $0.recording.songs.map(\.id) }) }

    /// What playback reads for a track: a file on the device, or the transfer of a format that starts early.
    func source(for song: Song, client: any ServerPort) async throws -> PlaybackSource {
        if let local = localFile(song) { return .file(local) }
        guard !retired, networkAllowed else { throw Failure.offline }
        if transport != nil, song.playbackTrack.canStartEarly { return .stream(transfer(for: song, client: client)) }
        return try await .file(file(for: song, client: client))
    }

    /// The local file of a track. A track that is not on the device downloads into the cache first.
    func file(for song: Song, client: any ServerPort) async throws -> URL {
        if let local = localFile(song) { return local }
        guard !retired, networkAllowed else { throw Failure.offline }
        // A download that loads this track already brings its bytes; a transfer would load them a second time.
        if transfers[song.id] == nil, let load = downloadLoad(of: song.id) {
            _ = await load.result
            try Task.checkCancellation()
            if let local = localFile(song) { return local }
        }
        guard !retired else { throw CancellationError() }
        if transport != nil { return try await transfer(for: song, client: client).finished() }
        if let running = fetches[song.id] { return try await running.value }
        let cached = files.cached(song)
        let task = Task {
            try await loader.fetch(song, to: cached, client: client, networkAllowed: { self.networkAllowed })
            return cached
        }
        fetches[song.id] = task
        defer { fetches[song.id] = nil }
        _ = try await task.value
        rescan()
        evict(keeping: cached)
        loaded?(song, cached, true)
        return cached
    }

    /// The transfer that playback of a track uses, started at once. Nil when the track is on the device, the
    /// network is off, or a test fetch loads whole files.
    func playbackTransfer(for song: Song, client: any ServerPort) -> TrackTransfer? {
        guard !retired, transport != nil, networkAllowed, !isOffline(song) else { return nil }
        return transfer(for: song, client: client)
    }

    /// The running transfer of a track, or a new one into the cache.
    @discardableResult
    func transfer(for song: Song, client: any ServerPort) -> TrackTransfer {
        if let running = transfers[song.id] { return running }
        let target = files.cached(song)
        let limit = cacheLimit
        let early = song.playbackTrack.canStartEarly
        let window = min(Self.rollingWindow, limit / 2)
        let transfer = TrackTransfer(
            songID: song.id,
            partial: files.cache.appending(path: target.lastPathComponent + ".\(UUID().uuidString).partial"),
            target: target, url: client.streamURL(songID: song.id), budget: budget,
            sizing: { length in
                // An unknown length stays whole; the Music limit then stops it, never an endless wait.
                guard let length, length > limit else { return .whole }
                return early ? .rolling(window) : .refuse
            },
            pressure: { [weak self] blocked in
                Task { @MainActor [weak self] in self?.relieve(blocked) }
            })
        transfers[song.id] = transfer
        transfer.whenFinished { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard self.transfers[transfer.songID] === transfer else { return }
                self.transferEnded(transfer)
                if transfer.hasCompleteFile { self.loaded?(song, transfer.target, false) }
            }
        }
        transport?(song, client, transfer)
        return transfer
    }

    /// Playback names every track that it needs now. The transfers that no one needs any more stop.
    func follow(_ plan: PlaybackPlan) {
        self.plan = plan
        cancelTransfers(except: plan.wanted)
    }

    /// Stops every other transfer that no download needs. Their partial bytes go.
    private func cancelTransfers(except kept: Set<String> = []) {
        let kept = kept.union(downloading)
        var removed = false
        for (id, transfer) in transfers where !kept.contains(id) {
            transfers[id] = nil
            transfer.cancel()
            removed = true
        }
        if removed { rescan() }
    }

    /// The Music limit blocks a write. Old files go first, then speculative transfers. Current playback stops
    /// with a storage failure only when nothing else can go (ADR 0060).
    private func relieve(_ blocked: TrackTransfer) {
        guard transfers[blocked.songID] === blocked else { return }
        // A rolling window needs only its own size, never room for the whole oversized resource.
        evict(room: blocked.storageNeed ?? TrackTransfer.rangeChunk)
        guard budget.availableBytes == 0 else { return }
        let downloading = downloading
        if !plan.pinned.contains(blocked.songID) && !downloading.contains(blocked.songID) {
            transfers[blocked.songID] = nil
            blocked.cancel()
            rescan()
            return
        }
        var removed = false
        for (id, transfer) in transfers where transfer !== blocked && !downloading.contains(id) {
            // The next opening waits for the current track to play; then its file can go.
            guard !plan.pinned.contains(id) || blocked.songID == plan.playing else { continue }
            transfers[id] = nil
            transfer.cancel()
            removed = true
        }
        if removed { rescan() }
        // Other open files can still hold bytes; they close soon. Only a track that fills the limit alone fails.
        guard budget.availableBytes == 0, blocked.songID == plan.playing,
            blocked.snapshot.available >= cacheLimit
        else { return }
        transfers[blocked.songID] = nil
        blocked.finish(.storage)
        rescan()
    }

    /// A new network path starts new throughput measurements.
    func networkPathChanged() {
        for transfer in transfers.values { transfer.restartMeasurement() }
    }

    private func transferEnded(_ transfer: TrackTransfer) {
        if transfers[transfer.songID] === transfer { transfers[transfer.songID] = nil }
        rescan()
        evict(keeping: transfer.target)
    }

    /// The complete file of a track on the device, or nil. It touches nothing.
    func completeFile(_ track: PlaybackTrack) -> URL? {
        offline.contains(track.id) ? files.complete(id: track.id, suffix: track.suffix) : nil
    }

    /// Local files supply the size even when the server omitted track sizes.
    func completeBytes(of recording: WorkIndex.Recording) -> Int64? {
        let files = recording.songs.compactMap { completeFile($0.playbackTrack) }
        guard !files.isEmpty, files.count == recording.songs.count else { return nil }
        return files.reduce(0) { $0 + TrackFiles.size(of: $1) }
    }

    private func localFile(_ song: Song) -> URL? {
        guard let file = files.fileToPlay(song) else { return nil }
        loaded?(song, file, true)
        return file
    }

    /// Downloads every track of a recording. It runs in the background; `progress` shows how far it is.
    func download(_ recording: WorkIndex.Recording, title: String, client: any ServerPort) {
        guard !retired, !isDownloaded(recording) else { return }
        let running = jobs[recording.id]
        if let running, !running.canRestart { return }
        failures[recording.id] = nil
        progress[recording.id] = 0
        if let running {
            // The menu shows the new download at once. It starts when the cancelled task released its files.
            running.requestRestart { [weak self] in self?.download(recording, title: title, client: client) }
            return
        }
        do {
            try remember(Pending(recording: recording, title: title))
        } catch {
            report(error, for: recording.id)
            progress[recording.id] = nil
            return
        }
        // Once the system session fails for this download, the remaining tracks skip it.
        let session = BackgroundSessionState()
        let job = DownloadJob(
            recording: recording, files: files,
            load: { [self] song, file in
                try await loader.fetch(
                    song, to: file, client: client, session: session, networkAllowed: { self.networkAllowed })
            },
            sharesTransfer: { [self] song in sharesTransfer(of: song) },
            transfer: { [self] song in transfer(for: song, client: client) })
        jobs[recording.id] = job
        let meter = Task {
            while !Task.isCancelled, isCurrent(job), !job.isCancelled {
                updateProgress(recording, client: client)
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
        job.start(
            kept: { self.rescan() },
            arrived: { song in
                self.loaded?(song, self.files.downloaded(song), false)
                self.updateProgress(recording, client: client)
                self.rescan()
            },
            finished: { result in
                meter.cancel()
                self.finish(job, title: title, result: result)
            })
    }

    /// Lists the finished recording or releases its tracks.
    private func finish(_ job: DownloadJob, title: String, result: Result<Void, any Error>) {
        guard isCurrent(job) else { return }
        let recording = job.recording
        var waitsForNetwork = false
        var keepsPending = false
        do {
            try result.get()
            let bytes: Int64 = recording.songs.reduce(0) { $0 + TrackFiles.size(of: files.downloaded($1)) }
            let completed = Download(
                id: recording.id, title: title, detail: recording.summary,
                songIDs: recording.songs.map(\.id), bytes: bytes, date: .now)
            // A failed list write must leave the complete files and the recovery record.
            keepsPending = true
            try saveManifest(downloads + [completed])
            keepsPending = false
        } catch {
            let cancelled = job.isCancelled || error.isCancellation
            waitsForNetwork = !cancelled && ServerTrouble(error) == .unreachable
            if !cancelled {
                report(error, for: recording.id)
            }
        }
        if !waitsForNetwork, !keepsPending {
            finishPending(recording)
        }
        progress[recording.id] = waitsForNetwork ? 0 : nil
        jobs[recording.id] = nil
        // A promoted transfer that playback still needs stays outside the limit until it ends.
        cancelTransfers(except: plan.wanted)
        rescan()
    }

    /// False after a sign-out: the job must then leave the state of the next account alone.
    private func isCurrent(_ job: DownloadJob) -> Bool { jobs[job.recording.id] === job }

    private func report(_ error: any Error, for id: String) {
        DownloadFailure.record(error, song: id)
        failures[id] = DownloadFailure.text(for: error)
    }

    private func finishPending(_ recording: WorkIndex.Recording) {
        do {
            try releaseTracks(recording.songs.map(\.id), excluding: recording.id)
            try forget(recording.id)
        } catch {
            report(error, for: recording.id)
        }
    }

    /// Removes tracks that no other pending or finished download holds.
    private func releaseTracks(_ songIDs: [String], excluding id: String? = nil) throws {
        let held = Set(downloads.flatMap(\.songIDs)).union(
            pending.filter { $0.recording.id != id }.flatMap { $0.recording.songs.map(\.id) })
        let released = Set(songIDs).subtracting(held)
        guard !released.isEmpty else { return }
        try files.release(released, remove: removeDownloadFile)
    }

    /// With a background session, a download shares only a transfer that runs already: a new one would stop when the
    /// app is suspended.
    private func sharesTransfer(of song: Song) -> Bool {
        transport != nil && (background == nil || transfers[song.id] != nil)
    }

    /// The parallel download load of a track while it runs. A stream cannot read its file before it is complete, so
    /// only whole-file reads wait for it.
    private func downloadLoad(of songID: String) -> Task<Void, any Error>? {
        jobs.values.lazy.compactMap { $0.load(for: songID) }.first
    }

    /// The download stops at once for the listener. Its task releases the files in the background.
    func cancelDownload(_ id: String) {
        progress[id] = nil
        failures[id] = nil
        let waiting = pending.first { $0.recording.id == id }
        if let job = jobs[id] {
            job.cancel()
        } else if let waiting {
            finishPending(waiting.recording)
            rescan()
        }
    }

    /// Gives a download under the ID of `WorkIndex.exactRoleRecordingID(of:)` the ID of the recording that holds its
    /// tracks now. A track stays with its old download until downloads hold the whole new recording, so no recording
    /// shows as downloaded in part. A running download keeps its ID; the next index moves it.
    func moveDownloads(in index: WorkIndex) {
        guard !downloads.isEmpty else { return }
        let stored = Set(downloads.map(\.id))
        var changed = downloads
        var touched = Set<String>()
        for recording in (index.composers.flatMap(\.works) + index.albumOnlyWorks).flatMap(\.recordings) {
            let old = Set(recording.songs.compactMap(WorkIndex.exactRoleRecordingID(of:))).intersection(stored)
            guard !old.isEmpty, jobs[recording.id] == nil else { continue }
            let sources = changed.filter { old.contains($0.id) || $0.id == recording.id }
            let songs = recording.songs.map(\.id)
            // An old download can stay with other tracks. It then holds none of these.
            guard var moved = sources.first(where: { old.contains($0.id) && !Set($0.songIDs).isDisjoint(with: songs) }),
                Set(sources.flatMap(\.songIDs)).isSuperset(of: songs)
            else { continue }
            moved.songIDs =
                songs + sources.filter { $0.id == recording.id }.flatMap(\.songIDs).filter { !songs.contains($0) }
            moved.id = recording.id
            moved.detail = recording.summary
            changed.removeAll { $0.id == recording.id }
            for position in changed.indices where old.contains(changed[position].id) {
                changed[position].songIDs.removeAll { songs.contains($0) }
            }
            changed.removeAll { old.contains($0.id) && $0.songIDs.isEmpty }
            changed.append(moved)
            touched.formUnion(old.union([recording.id]))
        }
        guard !touched.isEmpty else { return }
        let sizes = Dictionary(files.stored(in: files.downloads).map { ($0.id, $0.size) }, uniquingKeysWith: +)
        for position in changed.indices where touched.contains(changed[position].id) {
            changed[position].bytes = changed[position].songIDs.reduce(0) { $0 + (sizes[$1] ?? 0) }
        }
        do {
            try saveManifest(changed)
        } catch {
            for id in touched { report(error, for: id) }
        }
    }

    /// Removes a download. A track that another download also holds stays.
    func remove(_ download: Download) {
        do {
            try saveManifest(downloads.filter { $0.id != download.id })
            try releaseTracks(download.songIDs)
        } catch {
            report(error, for: download.id)
        }
        rescan()
    }

    func clearCache() {
        willClearMusic?()
        cancelTransfers()
        // An explicit download owns its shared partial file until it publishes the recording.
        let downloading = downloading
        files.remove(from: files.cache) { !downloading.contains($0.id) }
        rescan()
    }

    func retire() async {
        retired = true
        networkAllowed = false
        stopLoads()
        await stopping?.value
    }

    private func stopLoads() {
        let active = Array(jobs.values)
        let fetching = Array(fetches.values)
        for job in active { job.cancel() }
        jobs = [:]
        cancelTransfers()
        for task in fetching { task.cancel() }
        fetches = [:]
        let previous = stopping
        stopping = Task {
            await previous?.value
            for job in active { await job.finishCancellation() }
            for task in fetching { _ = await task.result }
        }
    }

    /// Signing out removes everything the account stored.
    func clearAll() {
        stopLoads()
        progress = [:]
        failures = [:]
        pending = []
        // A list that stays names files that are gone. The log of `JSONFile` holds the failure.
        try? JSONFile.remove(files.pending)
        downloads = []
        try? FileManager.default.removeItem(at: files.downloads)
        try? JSONFile.remove(files.manifest)
        clearCache()
    }

    /// Reads both folders again. The sets in this object follow the files, not the other way round.
    func rescan() {
        let cached = files.stored(in: files.cache)
        let kept = files.stored(in: files.downloads)
        // Partial bytes count under Music, but only a complete file plays offline (ADR 0060).
        cacheBytes = cached.reduce(0) { $0 + $1.size }
        downloadBytes = kept.reduce(0) { $0 + $1.size }
        let complete = Set((cached + kept).filter { !$0.isPartial }.map(\.id))
        // Each transfer ends with a scan, and a new set would rebuild what reads it.
        if complete != offline { offline = complete }
        budget.synchronize(Dictionary(cached.map { ($0.url, $0.size) }, uniquingKeysWith: { $1 }))
    }

    /// Deletes the least recently played cache files until every automatic byte, plus `room`, fits the limit.
    /// Partial files, the current track, the next opening and tracks of a running download stay.
    func evict(keeping keep: URL? = nil, room: Int64 = 0) {
        rescan()
        var excess = budget.storedBytes + max(room, 0) - cacheLimit
        guard excess > 0 else { return }
        let downloading = downloading
        for file in files.stored(in: files.cache).sorted(by: { $0.date < $1.date }) where excess > 0 {
            if file.url == keep || file.isPartial || plan.pinned.contains(file.id) || downloading.contains(file.id) {
                continue
            }
            files.remove(file)
            excess -= file.size
        }
        rescan()
    }

    private func updateProgress(_ recording: WorkIndex.Recording, client: any ServerPort) {
        guard progress[recording.id] != nil else { return }
        var received: Int64 = 0
        var expected: Int64 = 0
        for song in recording.songs {
            if let file = files.complete(song) {
                let size = TrackFiles.size(of: file)
                received += size
                expected += size
            } else {
                let transfer = transfers[song.id]?.snapshot
                let bytes = loader.progress(for: song.id) ?? backgroundProgress(song.id, client)
                let count = bytes?.received ?? transfer?.available ?? 0
                // A percentage needs every resource length. The server tags supply lengths before requests start.
                guard let length = bytes?.expected ?? transfer?.expected ?? song.size, length > 0 else { return }
                received += count
                expected += max(length, count)
            }
        }
        // Only the published recording proves completion.
        progress[recording.id] = expected > 0 ? min(0.99, Double(received) / Double(expected)) : 0
    }

    private func saveManifest(_ changed: [Download]) throws {
        try files.publishManifest(changed)
        downloads = changed
    }
}
