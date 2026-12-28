import SwiftUI

/// The controls of the playing row, centred in ink. Next Work and Stop follow
/// Next: the specimen has neither, but the queue needs them.
struct PlayerControls: View {
    let player: PlaybackSession
    let touch: () -> Void
    @ScaledMetric(relativeTo: .title2) private var icon = Layout.playerControlIcon
    @ScaledMetric(relativeTo: .title2) private var mainIcon = Layout.playerMainIcon

    var body: some View {
        let action = PlayAction(isCurrent: true, isPaused: player.isPaused)
        HStack(spacing: 0) {
            control("Previous", "backward.fill") { player.previous() }
            gap
            control(action.word(), action.systemImage, main: true) {
                player.togglePause()
            }
            gap
            control("Next", "forward.fill") { player.next() }
                .disabled(!player.hasNext)
            gap
            control("Next Work", "forward.end.fill") { player.nextItem() }
                .disabled(player.upNext.isEmpty)
            gap
            control("Stop", "stop.fill") { player.stop() }
        }
        .frame(maxWidth: .infinity)
        .buttonStyle(.borderless)
    }

    /// The specimen gap, closed on a narrow row so that all controls fit.
    private var gap: some View {
        Spacer(minLength: 0).frame(maxWidth: Layout.playerControlGap)
    }

    private func control(
        _ title: String, _ systemImage: String, main: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Control(title: title, systemImage: systemImage, size: main ? mainIcon : icon) {
            touch()
            action()
        }
    }

    /// An explicit ink replaces the dimming of a disabled button, so an off control takes the disabled colour.
    private struct Control: View {
        @Environment(\.isEnabled) private var isEnabled
        let title: String
        let systemImage: String
        let size: CGFloat
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: size))
                    .foregroundStyle(isEnabled ? Palette.textPrimary : Palette.textTertiary)
                    .frame(width: Measure.hitTarget, height: Measure.hitTarget)
                    .contentShape(.rect)
            }
            .accessibilityLabel(LocalizedStringKey(title))
        }
    }
}
