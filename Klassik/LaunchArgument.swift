import Foundation

/// Every launch argument of the UI walk. The walk writes the names as text, so a name changes in both places. A
/// setting needs no argument here: `UserDefaults` reads `-<key> <value>` by itself.
enum LaunchArgument: String, CaseIterable, Sendable {
    /// Starts signed out and with the state of a new installation.
    case resetServer = "-resetServer"
    /// Signs in to the fixture server without the taps.
    case walkSignIn = "-walkSignIn"
    case hideTips = "-hideTips"
    /// Shows the Back tip on every page.
    case showTips = "-showTips"
    /// Keeps the rules of the Back tip, as a listener meets them.
    case tipRules = "-tipRules"
    case traceBackSlide = "-traceBackSlide"
    /// Slows playback chrome motion so the walk can capture its intermediate frames.
    case slowTimelineEntry = "-slowTimelineEntry"
    /// Keeps the Undo of a deleted note.
    case holdUndo = "-holdUndo"
    /// Holds a scrub at the share of the bar height that follows.
    case pinScrub = "-pinScrub"
    case darkRoom = "-darkRoom"
    case darkPicture = "-darkPicture"
    case holdLookups = "-holdLookups"
    /// A device without a network, because a simulator shares the network of its Mac.
    case noNetwork = "-noNetwork"
    /// A device on a metered connection, on which the people lookup waits.
    case meteredNetwork = "-meteredNetwork"
    case slowMusic = "-slowMusic"
    /// Prepares local music for walks that need no system background session.
    case foregroundDownloads = "-foregroundDownloads"
    /// A startup request fails before the first slow answer from the server.
    case slowFirstAnswer = "-slowFirstAnswer"
    /// No star reaches the server.
    case offlineFavourites = "-offlineFavourites"

    func isSet(in arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains(rawValue)
    }

    /// The argument after this one.
    func value(in arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        guard let index = arguments.firstIndex(of: rawValue), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}

/// Every environment variable that the walk gives to the app.
enum LaunchVariable: String, CaseIterable, Sendable {
    /// The login of the fixture server.
    case serverURL = "KLASSIK_SERVER_URL"
    case username = "KLASSIK_USERNAME"
    case password = "KLASSIK_PASSWORD"
    /// The answers of MusicBrainz and Wikidata.
    case musicBrainzStub = "KLASSIK_MUSICBRAINZ_STUB"
    /// The answers of Wikidata, Wikipedia and Commons about people.
    case personStub = "KLASSIK_PERSON_STUB"
    /// The file for the steps of the work article lookup.
    case articleTrace = "KLASSIK_ARTICLE_TRACE"

    var value: String? { ProcessInfo.processInfo.environment[rawValue] }
}
