import Foundation
import MediaPlayer

@testable import Klassik
@testable import KlassikEngine

/// A server that lives in memory. It answers with addresses and holds no audio.
actor InMemoryServer: ServerPort {
    nonisolated let listeningDataKey: String

    init(listeningDataKey: String = "queue.\(UUID().uuidString)") {
        self.listeningDataKey = listeningDataKey
    }
    var queue: ServerPlayQueue?
    var scrobbles: [String] = []
    var scrobbleTimes: [Date] = []
    var scrobbleFailure = false
    private var losesScrobbleResponse = false
    var refusedSongs: Set<String> = []
    var scrobbleAttempts: [String] = []
    var scrobbleGate: CheckedContinuation<Void, Never>?
    var holdScrobble = false
    var isScrobbling: Bool { scrobbleGate != nil }
    var savedQueues: [[String]] = []
    var failure = false
    var saveError: (any Error)?
    var saveGate: CheckedContinuation<Void, Never>?
    var holdSave = false
    var isSaving: Bool { saveGate != nil }
    var restoreGate: CheckedContinuation<ServerPlayQueue?, Never>?
    var holdRestore = false
    var isRestoring: Bool { restoreGate != nil }

    func getPlayQueue() async throws -> ServerPlayQueue? {
        if holdRestore { return await withCheckedContinuation { restoreGate = $0 } }
        if failure { throw URLError(.notConnectedToInternet) }
        return queue
    }

    func savePlayQueue(ids: [String], current: String?, position: Int64) async throws {
        if let saveError { throw saveError }
        if failure { throw URLError(.notConnectedToInternet) }
        if holdSave { await withCheckedContinuation { saveGate = $0 } }
        savedQueues.append(ids)
        let songs = ids.map { Song(id: $0, title: $0, duration: 600) }
        queue = ServerPlayQueue(current: current, position: position, entry: songs)
    }

    func scrobble(id: String, time: Date) async throws {
        scrobbleAttempts.append(id)
        if holdScrobble { await withCheckedContinuation { scrobbleGate = $0 } }
        if refusedSongs.contains(id) { throw SubsonicError.server(code: 70, message: "Not available") }
        if scrobbleFailure { throw URLError(.badServerResponse) }
        if failure { throw URLError(.notConnectedToInternet) }
        scrobbles.append(id)
        scrobbleTimes.append(time)
        if losesScrobbleResponse {
            losesScrobbleResponse = false
            throw URLError(.networkConnectionLost)
        }
    }

    func song(_ id: String) throws -> Song? {
        if failure { throw URLError(.notConnectedToInternet) }
        let plays = zip(scrobbles, scrobbleTimes).filter { $0.0 == id }
        guard let last = plays.last else { return nil }
        return Song(
            id: id, title: id, playCount: plays.count,
            played: Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(last.1))
    }

    func loseNextScrobbleResponse() { losesScrobbleResponse = true }

    func setQueue(_ queue: ServerPlayQueue?) { self.queue = queue }
    func refuseSongs(_ ids: Set<String>) { refusedSongs = ids }
    func suspendScrobble() { holdScrobble = true }
    func releaseScrobble() {
        holdScrobble = false
        scrobbleGate?.resume()
        scrobbleGate = nil
    }
    func setScrobbleFailure(_ value: Bool) { scrobbleFailure = value }
    func suspendSave() { holdSave = true }
    func releaseSave() {
        holdSave = false
        saveGate?.resume()
        saveGate = nil
    }
    func setSaveError(_ error: (any Error)?) { saveError = error }
    func setFailure(_ value: Bool) { failure = value }
    func suspendRestore() { holdRestore = true }
    func releaseRestore(_ queue: ServerPlayQueue?) {
        restoreGate?.resume(returning: queue)
        restoreGate = nil
    }

    nonisolated func streamURL(songID: String) -> URL {
        URL(string: "https://music.example.org/stream/\(songID)")!
    }
}

/// An engine that plays nothing. It records what the session asks for, and a test makes it report positions
/// and movement ends.
@MainActor
final class FakeEngine: PlaybackEngine {
    struct Load: Equatable {
        var songs: [String]
        var movement: Int
        var offset: Double
    }

    enum Call: Equatable {
        case load(Load)
        case replace([String])
        case pause
        case resume
        case discard
    }

    var onEvent: (@MainActor (PlaybackEngineEvent) -> Void)?
    private(set) var isRunning = false
    private(set) var calls: [Call] = []
    private(set) var gain: Float = 0
    private(set) var file: PlaybackFileSource?
    private var songs: [String] = []
    /// The last track that the load asked for. A test moves it on, as the real engine does near a join.
    var requested = 0
    var requestedMovement: Int? { isRunning ? requested : nil }
    /// What `position(from:)` answers. A load sets it to the place that it starts at.
    var playing: (movement: Int, elapsed: Double)?
    /// The exact length of scheduled movements.
    var lengths: [Int: Double] = [:]
    var resumeError: (any Error)?
    /// Decoded audio on the node. The real engine never holds more than `GaplessEngine.decodedPeak`.
    var decodedSeconds: Double?
    /// Arrived encoded audio that the decoder has not read yet.
    var encodedSeconds = 0.0
    var bufferedSeconds: Double? { decodedSeconds.map { min($0, GaplessEngine.decodedPeak) + encodedSeconds } }

    var loads: [Load] {
        calls.compactMap { call in
            if case .load(let load) = call { load } else { nil }
        }
    }

    func load(_ songs: [PlaybackTrack], from movement: Int, offset: Double, file: @escaping PlaybackFileSource) {
        calls.append(.load(Load(songs: songs.map(\.id), movement: movement, offset: offset)))
        self.file = file
        self.songs = songs.map(\.id)
        requested = movement
        isRunning = true
        playing = (movement, offset)
    }

    func replace(_ songs: [PlaybackTrack]) -> Bool {
        let ids = songs.map(\.id)
        calls.append(.replace(ids))
        guard isRunning, ids.count > requested, ids.prefix(requested + 1) == self.songs.prefix(requested + 1) else {
            return false
        }
        self.songs = ids
        return true
    }

    func pause() {
        calls.append(.pause)
    }

    func resume() throws {
        calls.append(.resume)
        if let resumeError { throw resumeError }
    }

    func discard() {
        calls.append(.discard)
        isRunning = false
        playing = nil
        signalPath = nil
    }

    func setGain(_ decibels: Float) {
        gain = decibels
    }

    /// What the real engine reports for its graph. A test sets it.
    var signalPath: PlaybackSignalPath?
    private(set) var gainStageRequests: [Bool] = []

    func useGainStage(_ on: Bool) {
        gainStageRequests.append(on)
    }

    /// The trim hooks that the session set last. Nil keeps every frame.
    private(set) var paddingTrim: PaddingTrimHooks?
    private(set) var paddingTrimRequests: [Bool] = []

    func usePaddingTrim(_ hooks: PaddingTrimHooks?) {
        paddingTrim = hooks
        paddingTrimRequests.append(hooks != nil)
    }

    func position(from movement: Int) -> (movement: Int, elapsed: Double)? {
        playing
    }

    func duration(of movement: Int) -> Double? {
        lengths[movement]
    }

    /// A movement plays to its end and the next one begins.
    func end(_ movement: Int) {
        if movement + 1 < songs.count { playing = (movement + 1, 0) }
        onEvent?(.movementEnded(movement))
    }

    func report(_ event: PlaybackEngineEvent) {
        onEvent?(event)
    }
}

/// Keeps what the session last told the system players.
@MainActor
final class RecordingNowPlaying: NowPlayingCenter {
    var nowPlayingInfo: [String: Any]?
    var playbackState = MPNowPlayingPlaybackState.unknown
    var rate: Double? { nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double }
    var elapsed: Double? { nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double }
    var artwork: MPMediaItemArtwork? { nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork }
}
