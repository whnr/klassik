import MediaPlayer
import Testing
import UIKit

@testable import Klassik

/// A seek event with a fixed position.
private final class PositionEvent: MPChangePlaybackPositionCommandEvent {
    override var positionTime: TimeInterval { 4 }
}

/// MediaPlayer raises an exception when code calls `init` on a command event. The system makes the events,
/// so a test allocates one without `init`. The subclass above keeps no stored state.
func allocated<Event: MPRemoteCommandEvent>(_ type: Event.Type) -> Event {
    let object = (type as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue()
    return unsafeDowncast(object.unsafelyUnwrapped, to: Event.self)
}

/// What the system players show and ask for, without a queue or an engine.
@Suite(.serialized)
@MainActor
struct LockScreenTests {
    @MainActor private final class Player {
        var track: LockScreen.Track?
        var commands: [LockScreen.Command] = []
        var cover: UIImage?
    }

    /// The system holds the artwork and calls it from its own thread, as this box lets the test do.
    private struct Handed: @unchecked Sendable {
        let artwork: MPMediaItemArtwork
    }

    static func cover(_ colour: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format).image { context in
            colour.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }

    private func makeScreen(_ player: Player, _ center: RecordingNowPlaying) -> LockScreen {
        let screen = LockScreen(center: center)
        screen.connect(track: { player.track }, perform: { player.commands.append($0) })
        screen.coverImage = { _ in player.cover }
        screen.coverKey = { $0.id }
        return screen
    }

    private func track(_ id: String, elapsed: Double = 0, isPaused: Bool = false) -> LockScreen.Track {
        let song = Song(id: id, title: "Track \(id)", duration: 10)
        let recording = WorkIndex.Recording(id: "r", album: "Album", songs: [song])
        let work = WorkIndex.Work(
            id: "w", title: "Album", composer: "Fixture", isTagged: false, recordings: [recording])
        let labels = MovementNumbers.labels(of: [song], numbering: .automatic)
        return LockScreen.Track(
            song: song, text: NowPlayingText(song: song, label: labels[0], work: work), duration: 10,
            elapsed: elapsed, isPaused: isPaused)
    }

    @Test func theTrackStaysUntilClear() {
        let player = Player()
        let center = RecordingNowPlaying()
        let screen = makeScreen(player, center)
        player.track = track("a", elapsed: 3)
        screen.update()
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Track a")
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyPlaybackDuration] as? Double == 10)
        #expect(center.elapsed == 3)
        #expect(center.rate == 1)
        #expect(center.playbackState == .playing)
        player.track = track("a", elapsed: 4, isPaused: true)
        screen.update()
        #expect(center.elapsed == 4)
        #expect(center.rate == 0)
        #expect(center.playbackState == .paused)
        player.track = nil
        screen.update()
        #expect(center.nowPlayingInfo != nil)
        screen.clear()
        #expect(center.nowPlayingInfo == nil)
        #expect(center.playbackState == .stopped)
    }

    @Test func theArtworkStaysWhileTracksShareOneCover() async throws {
        let player = Player()
        let center = RecordingNowPlaying()
        let screen = makeScreen(player, center)
        defer { screen.clear() }
        player.cover = Self.cover(.red)
        screen.coverKey = { _ in "disc" }
        player.track = track("a")
        screen.update()
        try await settle { center.artwork != nil }
        let before = try #require(center.artwork)
        player.track = track("b")
        screen.update()
        // The artwork never goes nil between the tracks, so the lock screen does not flicker.
        #expect(center.artwork === before)
        try await Task.sleep(for: .milliseconds(20))
        #expect(center.artwork === before)
    }

    /// A loaded cover shows the track again. The place must be the one of that moment, or the time jumps back.
    @Test func aLateCoverKeepsTheElapsedTime() async throws {
        let player = Player()
        let center = RecordingNowPlaying()
        let screen = makeScreen(player, center)
        defer { screen.clear() }
        player.track = track("a", elapsed: 1)
        screen.update()
        try await Task.sleep(for: .milliseconds(20))
        #expect(center.artwork == nil)
        player.cover = Self.cover(.blue)
        player.track = track("a", elapsed: 5)
        screen.coverChanged()
        try await settle { center.artwork != nil }
        #expect(center.elapsed == 5)
        let handed = Handed(artwork: try #require(center.artwork))
        // The system asks for the image on a thread of its own; a main-actor handler would trap there.
        let image = await Task.detached { handed.artwork.image(at: CGSize(width: 4, height: 4)) }.value
        #expect(image === player.cover)
    }

    /// The system calls the handlers that `addTarget` gets from a thread of its own. A handler that expects the main
    /// actor traps there, before it reaches the player.
    @Test func handlersWorkOnAnotherThread() async throws {
        let player = Player()
        let handlers = LockScreen.handlers { player.commands.append($0) }
        let plain: [(handler: LockScreen.Handlers.Handler, command: LockScreen.Command)] = [
            (handlers.play, .play), (handlers.pause, .pause), (handlers.toggle, .toggle), (handlers.next, .next),
            (handlers.previous, .previous),
        ]
        for (handler, command) in plain {
            let done = await Task.detached { handler(allocated(MPRemoteCommandEvent.self)) == .success }.value
            #expect(done)
            try await settle { player.commands.last == command }
        }
        let sought = await Task.detached { handlers.seek(allocated(PositionEvent.self)) == .success }.value
        #expect(sought)
        try await settle { player.commands.last == .seek(4) }
        let refused = await Task.detached { handlers.seek(allocated(MPRemoteCommandEvent.self)) == .commandFailed }
            .value
        #expect(refused)
        #expect(player.commands.count == 6)
    }

    private func settle(until condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition(), "The lock screen did not reach the expected state")
    }
}
