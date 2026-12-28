import SwiftUI

/// What a play control does on a tap. The control of the playing item pauses and resumes; any other starts its item.
enum PlayAction {
    case play
    case pause
    case resume

    init(isCurrent: Bool, isPaused: Bool) {
        self = !isCurrent ? .play : isPaused ? .resume : .pause
    }

    var systemImage: String { self == .pause ? "pause.fill" : "play.fill" }

    /// The catalog key of the action. `play` is the key of a control that names what it starts.
    func word(_ play: String = "Play") -> String {
        switch self {
        case .play: play
        case .pause: "Pause"
        case .resume: "Resume"
        }
    }
}

/// The face of a round play button in a row: the tint while its item plays, and faint while it does not.
struct RoundPlayLabel: View {
    let action: PlayAction

    var body: some View {
        Image(systemName: action.systemImage)
            .typeStyle(.caption1)
            .foregroundStyle(action == .play ? Palette.textSecondary : Palette.tint)
            .frame(width: Layout.roundButton, height: Layout.roundButton)
            .background(Palette.fillQuiet, in: .circle)
    }
}
