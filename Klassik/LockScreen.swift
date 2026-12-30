import MediaPlayer
import UIKit

/// The lock screen, Control Center and the headphone buttons: what they show, and what they ask for.
@MainActor
final class LockScreen {
    /// What the system players show of the audible track.
    struct Track {
        var song: Song
        var text: NowPlayingText
        var duration: Double
        var elapsed: Double
        var isPaused: Bool
    }

    /// What the lock screen and Control Center ask for.
    enum Command: Equatable, Sendable {
        case play
        case pause
        case toggle
        case next
        case previous
        case seek(Double)
    }

    /// The kept cover of a song, or nil. AppModel reads it from the cover store, so the system players never
    /// wait for the network (ADR 0059).
    var coverImage: (@MainActor (Song) async -> UIImage?)?
    /// The identity of the kept cover of a song, or nil. Songs with the same key share one picture, so the system
    /// players keep their artwork when the movement changes inside one recording.
    var coverKey: (@MainActor (Song) -> String?)?
    /// The lock screen shows Next as unavailable where the app has none.
    var hasNext = false {
        didSet { remoteCommands?.nextTrackCommand.isEnabled = hasNext }
    }

    private let center: any NowPlayingCenter
    private let remoteCommands: MPRemoteCommandCenter?
    private let targets = RemoteCommandTargets()
    /// The audible track at this moment, or nil when nothing plays.
    private var track: @MainActor () -> Track? = { nil }
    /// The shown cover and the key that it belongs to.
    private var artwork: (key: String, artwork: MPMediaItemArtwork)?
    /// The cover key that loads now.
    private var artworkLoading: String?

    init(center: any NowPlayingCenter, remoteCommands: MPRemoteCommandCenter? = .shared()) {
        self.center = center
        self.remoteCommands = remoteCommands
    }

    /// Shows the track of one player and sends it the commands of the system.
    func connect(track: @escaping @MainActor () -> Track?, perform: @escaping @MainActor @Sendable (Command) -> Void) {
        self.track = track
        guard let center = remoteCommands else { return }
        let handlers = Self.handlers(perform: perform)
        targets.add(center.playCommand, handlers.play)
        targets.add(center.pauseCommand, handlers.pause)
        targets.add(center.togglePlayPauseCommand, handlers.toggle)
        targets.add(center.nextTrackCommand, handlers.next)
        targets.add(center.previousTrackCommand, handlers.previous)
        targets.add(center.changePlaybackPositionCommand, handlers.seek)
    }

    /// Shows the audible track as it is now. Without one, the system players keep what they show until `clear`.
    func update() {
        guard let track = self.track() else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.text.title,
            MPMediaItemPropertyArtist: track.text.artist,
            MPMediaItemPropertyAlbumTitle: track.text.album,
            MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: track.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: track.isPaused ? 0.0 : 1.0,
        ]
        if let artwork, artwork.key == coverKey?(track.song) {
            info[MPMediaItemPropertyArtwork] = artwork.artwork
        } else {
            artwork = nil
            loadArtwork(for: track.song)
        }
        center.nowPlayingInfo = info
        // macOS reads the play state here. iOS reads it from the audio output, which the engine stops on Pause.
        center.playbackState = track.isPaused ? .paused : .playing
    }

    func clear() {
        artwork = nil
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
    }

    func retire() {
        targets.removeAll()
        track = { nil }
        clear()
    }

    /// The kept cover of the playing song changed, for example after it arrived from the server. The shown
    /// cover stays until the new one is loaded.
    func coverChanged() {
        guard let track = self.track() else { return }
        artworkLoading = nil
        loadArtwork(for: track.song)
    }

    /// A track change shows the new cover when it is loaded. Until then, the system players show none, never the
    /// cover of another album.
    private func loadArtwork(for song: Song) {
        guard let key = coverKey?(song), artworkLoading != key, let coverImage else { return }
        artworkLoading = key
        Task { [weak self] in
            let image = await coverImage(song)
            guard let self, self.artworkLoading == key else { return }
            self.artworkLoading = nil
            guard let image, self.track().flatMap({ self.coverKey?($0.song) }) == key else { return }
            self.artwork = (key, Self.artwork(image))
            self.update()
        }
    }

    /// The system asks for the image on a thread of its own, so the handler has no actor (see `handlers`).
    private nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }

    /// One handler for each remote command, ready for `addTarget`.
    struct Handlers: Sendable {
        typealias Handler = @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus
        let play: Handler
        let pause: Handler
        let toggle: Handler
        let next: Handler
        let previous: Handler
        let seek: Handler
    }

    /// The system calls these from a thread of its own. A closure that a main-actor method writes would be
    /// main-actor too, and it would trap at entry on that thread. Here the closures have no actor, and each
    /// command moves to the main actor, where the state lives.
    nonisolated static func handlers(perform: @escaping @MainActor @Sendable (Command) -> Void) -> Handlers {
        func forward(_ command: Command) -> Handlers.Handler {
            { @Sendable _ in
                Task { @MainActor in perform(command) }
                return .success
            }
        }
        return Handlers(
            play: forward(.play), pause: forward(.pause), toggle: forward(.toggle), next: forward(.next),
            previous: forward(.previous),
            seek: { @Sendable event in
                guard let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                    return .commandFailed
                }
                Task { @MainActor in perform(.seek(time)) }
                return .success
            })
    }
}
