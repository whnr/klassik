import Observation
import SwiftUI

/// UIKit owns the system chrome; the overlay keeps its content clear without joining a navigation container.
@MainActor @Observable
final class PlayerOverlayLayout {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    /// The place of the sheet that holds the player.
    var place = PlayerPlace.down
    /// Counts the times that the player left and VoiceOver needs a new control.
    var focusReturns = 0

    /// True until the sheet is down, also when the navigator closed the player. VoiceOver reads the player in this
    /// time and the page after it, never both.
    func coversPage(isOpen: Bool) -> Bool { isOpen || place != .down }

    static func bottomInset(viewBottom: CGFloat, tabTop: CGFloat, keyboardVisible: Bool) -> CGFloat {
        // The keyboard safe area already excludes the covered tab bar. Another inset leaves visible rows outside the list's hit area.
        keyboardVisible ? 0 : max(0, viewBottom - tabTop)
    }
}

/// One player above the tabs and below the native tab bar.
struct PlayerOverlayLayer: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @Environment(PlayerOverlayLayout.self) private var layout
    @State private var lastItem: QueueItem?

    var body: some View {
        ZStack {
            // The player stays until its sheet is down.
            if layout.coversPage(isOpen: navigator.isPlayerOpen), let item = model.playback.item ?? lastItem {
                PlayerOverlay(item: item)
                    // A tip stands at its control, so it waits until the player stands.
                    .environment(\.isFrontPage, navigator.isPlayerOpen && layout.place == .up)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container)
        .onChange(of: model.playback.item?.id, initial: true) { _, _ in
            // The last item stays in the overlay while it slides away.
            if let item = model.playback.item { lastItem = item }
            navigator.playbackChanged(hasItem: model.playback.item != nil)
        }
    }
}

private struct PlayerOverlay: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PlayerOverlayLayout.self) private var layout
    let item: QueueItem

    /// The specimen's rise: the old content leaves upwards, the next one comes from below.
    private static let rise = AnyTransition.asymmetric(
        insertion: .offset(y: Layout.riseIn).combined(with: .opacity),
        removal: .offset(y: -Layout.riseOut).combined(with: .opacity))

    /// The system bar button sits one page edge from the screen edge.
    private var menuEdge: CGFloat { Layout.edge }
    /// The room of the menu at the right end of the handle row; the same room at the left keeps the handle centred.
    private var menuWidth: CGFloat { Measure.hitTarget + menuEdge }

    var body: some View {
        VStack(spacing: 0) {
            // The handle and the menu share no area: a tap on the menu that lands on the handle closes the player.
            HStack(spacing: 0) {
                Color.clear.frame(width: menuWidth, height: Measure.hitTarget)
                Button {
                    navigator.closePlayer()
                } label: {
                    Capsule()
                        .fill(Palette.textTertiary)
                        .frame(width: Layout.grabberWidth, height: Layout.grabberHeight)
                        .frame(maxWidth: .infinity)
                        .frame(height: Measure.hitTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close the player")
                .accessibilityIdentifier("player-handle")
                // specimen menu.html, Player: the menu of what plays has the download and the tags, no queue items.
                PageMenuButton(
                    target: PageMenuTarget(
                        kind: .player, item: item, album: item.recording.albumKey.flatMap { model.library.album($0) }),
                    flat: true
                )
                .padding(.trailing, menuEdge)
            }
            // The rows of the page draw past the edge of their list (scrollClipDisabled). The bar stays above
            // them, so a scrolled or bouncing row never covers the menu or takes its press.
            .zIndex(1)
            ZStack {
                // When an item ends, its content leaves upwards and the next item rises in its place.
                RecordingView(
                    work: item.work, recording: item.recording,
                    album: item.recording.albumKey.flatMap { model.library.album($0) }, isOverlay: true
                )
                .environment(\.washOwner, item.id)
                .id(item.id)
                .transition(reduceMotion ? .opacity : Self.rise)
            }
            .animation(Motion.rise.animation(reduceMotion: reduceMotion), value: item.id)
            .clipped()
        }
        .padding(.top, layout.top)
        .padding(.bottom, layout.bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { PlayerGround() }
        .coverWash(
            item: item.id,
            song: model.playback.item?.id == item.id ? model.playback.coverSong : item.recording.songs.first,
            isPlaying: model.playback.item?.id == item.id
        )
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { navigator.closePlayer() }
        .accessibilityIdentifier("player-overlay")
    }
}
