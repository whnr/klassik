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

    enum Kind: Sendable {
        case string, bool, integer, double, strings, url
        /// A dictionary of texts.
        case texts
        /// A value that the app stores as JSON bytes.
        case json
    }

    var kind: Kind { entry.kind }

    /// A setting outside the backup never enters a file and never leaves one: no account, no server answer, no
    /// device limit, no place in the app.
    var isInBackup: Bool { entry.isInBackup }

    /// No default, so that a new setting cannot miss its place in the backup.
    private var entry: (kind: Kind, isInBackup: Bool) {
        switch self {
        case .accent: (.string, true)
        case .timelineSide: (.string, true)
        case .separatesPartialWorks: (.bool, true)
        case .swipeLeading: (.strings, true)
        case .swipeTrailing: (.strings, true)
        case .tintStrength: (.double, true)
        case .scrobbles: (.bool, true)
        case .volumeLeveling: (.string, true)
        case .showsAudioQuality: (.bool, true)
        case .closesMP3Gaps: (.bool, true)
        case .movementNumbers: (.string, true)
        case .textFallback: (.string, true)
        case .classicalFilter: (.json, true)
        case .musicLimit: (.integer, false)
        case .staysOffline: (.bool, false)
        case .showsTaps: (.bool, false)
        case .classicalFilterSet: (.bool, false)
        case .firstComposer: (.bool, false)
        case .firstPassDone: (.string, false)
        case .shownTips: (.strings, false)
        case .backTipShown: (.bool, false)
        case .chronologyPlace: (.json, false)
        case .dailyPick: (.texts, false)
        case .legacyLibraryRows: (.strings, false)
        case .serverURL: (.url, false)
        case .serverUsername: (.string, false)
        case .accounts: (.json, false)
        case .serverInfo: (.json, false)
        }
    }
}
