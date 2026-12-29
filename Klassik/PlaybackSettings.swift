import Foundation
import KlassikEngine
import Observation

/// The playback settings of the listener. Each change is saved at once. A setting that the listener never chose
/// stays out of `defaults`, so a backup leaves it out too.
@MainActor @Observable
final class PlaybackSettings {
    var scrobblesEnabled: Bool {
        didSet { defaults.set(scrobblesEnabled, forKey: Setting.scrobbles.rawValue) }
    }
    var leveling: VolumeLeveling {
        didSet { defaults.set(leveling.rawValue, forKey: Setting.volumeLeveling.rawValue) }
    }
    var showsAudioQuality: Bool {
        didSet { defaults.set(showsAudioQuality, forKey: Setting.showsAudioQuality.rawValue) }
    }
    var movementNumbering: MovementNumbering {
        didSet { defaults.set(movementNumbering.rawValue, forKey: Setting.movementNumbers.rawValue) }
    }
    var closesMP3Gaps: Bool {
        didSet { defaults.set(closesMP3Gaps, forKey: Setting.closesMP3Gaps.rawValue) }
    }

    private let defaults: UserDefaults

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        scrobblesEnabled = defaults.object(forKey: Setting.scrobbles.rawValue) as? Bool ?? true
        leveling = defaults.string(forKey: Setting.volumeLeveling.rawValue).flatMap(VolumeLeveling.init) ?? .work
        showsAudioQuality = defaults.bool(forKey: Setting.showsAudioQuality.rawValue)
        movementNumbering =
            defaults.string(forKey: Setting.movementNumbers.rawValue).flatMap(MovementNumbering.init) ?? .automatic
        closesMP3Gaps = defaults.bool(forKey: Setting.closesMP3Gaps.rawValue)
    }
}
