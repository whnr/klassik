import Foundation
import Testing

@testable import Klassik
@testable import KlassikEngine

/// The keys are written out here: an installation holds them, so a rename loses the choices of the listener.
@MainActor
struct PlaybackSettingsTests {
    private func defaults(_ stored: [String: Any] = [:]) throws -> UserDefaults {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        for (key, value) in stored { defaults.set(value, forKey: key) }
        return defaults
    }

    @Test func settingsOfAnExistingInstallationStay() throws {
        let stored: [String: Any] = [
            "player.scrobbles": false, "player.volumeLeveling": "album", "player.showsAudioQuality": true,
            "player.movementNumbers": "roman", "player.closesMP3Gaps": true,
        ]
        let settings = PlaybackSettings(try defaults(stored))
        #expect(!settings.scrobblesEnabled)
        #expect(settings.leveling == .album)
        #expect(settings.showsAudioQuality)
        #expect(settings.movementNumbering == .roman)
        #expect(settings.closesMP3Gaps)
    }

    @Test func eachChoiceIsSavedUnderItsKey() throws {
        let defaults = try defaults()
        let settings = PlaybackSettings(defaults)
        settings.scrobblesEnabled = false
        settings.leveling = .off
        settings.showsAudioQuality = true
        settings.movementNumbering = .arabic
        settings.closesMP3Gaps = true
        #expect(defaults.object(forKey: "player.scrobbles") as? Bool == false)
        #expect(defaults.string(forKey: "player.volumeLeveling") == "off")
        #expect(defaults.bool(forKey: "player.showsAudioQuality"))
        #expect(defaults.string(forKey: "player.movementNumbers") == "arabic")
        #expect(defaults.bool(forKey: "player.closesMP3Gaps"))
    }

    /// A backup carries only stored settings, so one choice must not store the defaults of the others.
    @Test func aSettingThatNobodyChoseIsNotStored() throws {
        let defaults = try defaults()
        let settings = PlaybackSettings(defaults)
        #expect(settings.scrobblesEnabled)
        #expect(settings.leveling == .work)
        #expect(!settings.showsAudioQuality)
        #expect(settings.movementNumbering == .automatic)
        #expect(!settings.closesMP3Gaps)
        settings.leveling = .track
        #expect(BackupSettings.read(defaults) == ["player.volumeLeveling": .string("track")])
    }

    @Test func anUnknownValueCountsAsTheDefault() throws {
        let stored = ["player.volumeLeveling": "loud", "player.movementNumbers": "greek"]
        let settings = PlaybackSettings(try defaults(stored))
        #expect(settings.leveling == .work)
        #expect(settings.movementNumbering == .automatic)
    }
}
