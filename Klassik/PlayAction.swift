import Foundation

/// What a play control does on a tap. The control of the playing item pauses and resumes; any other starts its item.
enum PlayAction {
    case play
    case pause
    case resume

    init(isCurrent: Bool, isPaused: Bool) {
        self = !isCurrent ? .play : isPaused ? .resume : .pause
    }

    /// The outlined symbol, as a menu draws it.
    var symbol: String { self == .pause ? "pause" : "play" }

    /// The filled symbol of a button.
    var systemImage: String { symbol + ".fill" }

    /// The catalog key of the action. `play` is the key of a control that names what it starts.
    func word(_ play: String = "Play") -> String {
        switch self {
        case .play: play
        case .pause: "Pause"
        case .resume: "Resume"
        }
    }
}
