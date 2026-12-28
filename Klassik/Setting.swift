import Foundation

/// Every value that the app keeps in `UserDefaults`, by its key. An installed app holds the keys and the types, so
/// neither changes. The queue and the plays that wait are the one exception: they are listening data of an account,
/// under `ServerPort.listeningDataKey`.
enum Setting: String, CaseIterable, Sendable {
    // The choices of the listener.
    case accent = "accentFamily"
    case timelineSide = "timeline.side"
    case separatesPartialWorks = "composerWorks.separatePartial"
    case swipeLeading = "swipe.leading"
    case swipeTrailing = "swipe.trailing"
    case tintStrength = "player.tintStrength"
    case scrobbles = "player.scrobbles"
    case volumeLeveling = "player.volumeLeveling"
    case showsAudioQuality = "player.showsAudioQuality"
    case closesMP3Gaps = "player.closesMP3Gaps"
    case movementNumbers = "player.movementNumbers"
    case textFallback = "settings.textFallback"
    /// The key in a backup. The device holds one filter for each server and user, under `key(of:)`.
    case classicalFilter = "library.classicalFilter"

    // What fits this device only: its space, its connection, its diagnostics.
    case musicLimit = "store.cacheLimit"
    case staysOffline = "offline.stay"
    case showsTaps = "showTaps"

    // What the app remembers by itself.
    /// Whether the listener set the filter of a server and user with Continue, under `key(of:)`.
    case classicalFilterSet = "library.classicalFilterSet"
    /// Whether a listener who signed in through Onboarding still picks a first composer, under `key(of:)`. An update
    /// of the app sets nothing, so a listener who knows the app never sees the step.
    case firstComposer = "library.classicalFilterFirstComposer"
    case firstPassDone = "lookups.firstPassDone"
    case shownTips = "tips.shown"
    /// Older builds kept the Back tip here. It counts as one of the shown tips.
    case backTipShown = "backTipShown"
    case chronologyPlace = "chronology.position"
    case dailyPick = "library.dailyPick"
    /// Older builds kept the row order of the Library here. The device file takes it over once.
    case legacyLibraryRows = "library.rows"

    // The account. The password is in the Keychain.
    case serverURL = "server.url"
    case serverUsername = "server.username"
    case accounts = "server.accounts"
    case serverInfo = "server.info"

    /// The key of a setting that the device keeps for each server and user.
    func key(server: URL, username: String) -> String { "\(rawValue).\(server.absoluteString)|\(username)" }

    /// The types that a backup carries. `Backup.swift` reads, checks and writes each of them without a default case,
    /// so a type that it cannot carry does not compile here.
    enum BackupKind: CaseIterable, Sendable {
        case string, bool, double, strings
        /// A value that the app stores as JSON bytes.
        case json
    }

    enum DeviceKind: Sendable {
        case string, bool, integer, strings, url
        /// A dictionary of texts.
        case texts
        /// A value that the app stores as JSON bytes.
        case json
    }

    /// The type of a setting and its place.
    enum Entry: Sendable {
        case backup(BackupKind)
        /// The setting never enters a file and never leaves one: no account, no server answer, no device limit, no
        /// place in the app.
        case device(DeviceKind)
    }

    /// No default, so that a new setting cannot miss its place in the backup.
    var entry: Entry {
        switch self {
        case .accent: .backup(.string)
        case .timelineSide: .backup(.string)
        case .separatesPartialWorks: .backup(.bool)
        case .swipeLeading: .backup(.strings)
        case .swipeTrailing: .backup(.strings)
        case .tintStrength: .backup(.double)
        case .scrobbles: .backup(.bool)
        case .volumeLeveling: .backup(.string)
        case .showsAudioQuality: .backup(.bool)
        case .closesMP3Gaps: .backup(.bool)
        case .movementNumbers: .backup(.string)
        case .textFallback: .backup(.string)
        case .classicalFilter: .backup(.json)
        case .musicLimit: .device(.integer)
        case .staysOffline: .device(.bool)
        case .showsTaps: .device(.bool)
        case .classicalFilterSet: .device(.bool)
        case .firstComposer: .device(.bool)
        case .firstPassDone: .device(.string)
        case .shownTips: .device(.strings)
        case .backTipShown: .device(.bool)
        case .chronologyPlace: .device(.json)
        case .dailyPick: .device(.texts)
        case .legacyLibraryRows: .device(.strings)
        case .serverURL: .device(.url)
        case .serverUsername: .device(.string)
        case .accounts: .device(.json)
        case .serverInfo: .device(.json)
        }
    }
}
