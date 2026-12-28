import Foundation
import KlassikEngine
import Observation

/// The playback settings of the listener. Each change is saved at once. A setting that the listener never chose
/// stays out of `defaults`, so a backup leaves it out too.
@MainActor @Observable
final class PlaybackSettings {
    nonisolated static let scrobblesKey = "player.scrobbles"
    nonisolated static let levelingKey = "player.volumeLeveling"
    nonisolated static let showsAudioQualityKey = "player.showsAudioQuality"
    nonisolated static let movementNumberingKey = "player.movementNumbers"
    nonisolated static let closesMP3GapsKey = "player.closesMP3Gaps"

    var scrobblesEnabled: Bool {
        didSet { defaults.set(scrobblesEnabled, forKey: Self.scrobblesKey) }
    }
    var leveling: VolumeLeveling {
        didSet { defaults.set(leveling.rawValue, forKey: Self.levelingKey) }
    }
    var showsAudioQuality: Bool {
        didSet { defaults.set(showsAudioQuality, forKey: Self.showsAudioQualityKey) }
    }
    var movementNumbering: MovementNumbering {
        didSet { defaults.set(movementNumbering.rawValue, forKey: Self.movementNumberingKey) }
    }
    var closesMP3Gaps: Bool {
        didSet { defaults.set(closesMP3Gaps, forKey: Self.closesMP3GapsKey) }
    }

    private let defaults: UserDefaults

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        scrobblesEnabled = defaults.object(forKey: Self.scrobblesKey) as? Bool ?? true
        leveling = defaults.string(forKey: Self.levelingKey).flatMap(VolumeLeveling.init) ?? .work
        showsAudioQuality = defaults.bool(forKey: Self.showsAudioQualityKey)
        movementNumbering =
            defaults.string(forKey: Self.movementNumberingKey).flatMap(MovementNumbering.init) ?? .automatic
        closesMP3Gaps = defaults.bool(forKey: Self.closesMP3GapsKey)
    }
}
