import SwiftUI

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
