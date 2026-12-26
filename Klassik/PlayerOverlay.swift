import Observation
import SwiftUI
import UIKit

/// UIKit owns the system chrome; the overlay keeps its content clear without joining a navigation container.
@MainActor @Observable
final class PlayerOverlayLayout {
    var top: CGFloat = 0
    var bottom: CGFloat = 0

    static func bottomInset(viewBottom: CGFloat, tabTop: CGFloat, keyboardVisible: Bool) -> CGFloat {
        // The keyboard safe area already excludes the covered tab bar. Another inset leaves visible rows outside the list's hit area.
        keyboardVisible ? 0 : max(0, viewBottom - tabTop)
    }
}

/// The drag that closes the player. The handle and the heading of the player (cover, title, subtitle and names) take it, so the player
/// follows the finger and shows the page below, as the works sheet of Chronology does. Rows below the heading scroll.
@MainActor struct PlayerCloseDrag {
    /// How far the finger has pulled the player down. It returns to zero when the finger lifts.
    let pulled: GestureState<CGFloat>
    /// The finger lifted. The player returns or leaves from there, at the speed of the finger.
    let lifted: (PullLift) -> Void
    /// Closes the player at a speed in points per second.
    let close: (CGFloat) -> Void
    /// The pull of a drag that started on the hero, which UIKit tracks and SwiftUI cannot reset by itself.
    let heroPull: Binding<CGFloat>

    var gesture: some Gesture {
        DragGesture()
            .updating(pulled) { value, state, _ in state = max(0, value.translation.height) }
            .onEnded { value in
                lifted(PullLift(pull: value.translation.height, speed: value.velocity.height))
            }
    }

    /// The drag from the hero. It begins only for a downward move, so an upward drag reaches the page scroll.
    var heroGesture: some UIGestureRecognizerRepresentable { HeroDrag(drag: self) }

    /// DragGesture cannot refuse a drag once it has started, and a high-priority one then takes the page scroll.
    private struct HeroDrag: UIGestureRecognizerRepresentable {
        let drag: PlayerCloseDrag

        final class Coordinator: NSObject, UIGestureRecognizerDelegate {
            func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
                guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
                // Velocity is an estimate that can be zero or jitter at the first callback, and a refusal
                // fails the recognizer for the whole touch. Translation is the settled distance; velocity
                // only decides while the translation is still zero. The page scroll pan is not made
                // simultaneous: UIKit lets this pan win by failing the scroll only when it begins first.
                let move = pan.translation(in: pan.view)
                if move != .zero { return move.y > 0 && abs(move.y) > abs(move.x) }
                let velocity = pan.velocity(in: pan.view)
                return velocity.y > 0 && abs(velocity.y) > abs(velocity.x)
            }
        }

        func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

        func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
            let pan = UIPanGestureRecognizer()
            pan.delegate = context.coordinator
            return pan
        }

        func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
            let pull = pan.translation(in: pan.view).y
            switch pan.state {
            case .changed:
                drag.heroPull.wrappedValue = max(0, pull)
            case .ended:
                drag.lifted(PullLift(pull: pull, speed: pan.velocity(in: pan.view).y))
                drag.heroPull.wrappedValue = 0
            case .cancelled, .failed:
                drag.heroPull.wrappedValue = 0
            default:
                break
            }
        }
    }
}

/// One player above the places and below the native tab bar.
struct PlayerOverlayLayer: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastItem: QueueItem?
    /// The speed of the finger that closes the player. A tap closes it from rest.
    @State private var closeSpeed: CGFloat = 0
    @State private var height: CGFloat = 0

    var body: some View {
        ZStack {
            if navigator.isPlayerOpen, let item = model.playback.item ?? lastItem {
                PlayerOverlay(item: item) { speed in
                    closeSpeed = speed
                    navigator.closePlayer()
                }
                .environment(\.isFrontPage, navigator.isPlayerOpen)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            height = $0
        }
        .animation(
            Motion.rise.animation(from: 0, to: height, speed: closeSpeed, reduceMotion: reduceMotion),
            value: navigator.isPlayerOpen
        )
        .onChange(of: navigator.isPlayerOpen) { closeSpeed = 0 }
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
    let close: (CGFloat) -> Void
    @GestureState private var dragged: CGFloat = 0
    @State private var heroPulled: CGFloat = 0
    /// Where and how fast the last finger left the player.
    @State private var lift = PullLift()
    /// The pull that closed the player. The slide out starts from it.
    @State private var leaving: CGFloat?

    /// A fling that would carry the player this far closes it.
    private static let closingFling = 240.0

    /// The specimen's rise: the old content leaves upwards, the next one comes from below.
    private static let rise = AnyTransition.asymmetric(
        insertion: .offset(y: Layout.riseIn).combined(with: .opacity),
        removal: .offset(y: -Layout.riseOut).combined(with: .opacity))

    /// The system bar button sits one page edge from the screen edge.
    private var menuEdge: CGFloat { Layout.edge }
    /// The room of the menu at the right end of the handle row; the same room at the left keeps the handle centred.
    private var menuWidth: CGFloat { Measure.hitTarget + menuEdge }

    private var pulled: CGFloat { dragged + heroPulled }

    private var closeDrag: PlayerCloseDrag {
        PlayerCloseDrag(
            pulled: $dragged,
            lifted: {
                lift = $0
                guard $0.leaves(fling: Self.closingFling) else { return }
                leaving = $0.pull
                close($0.speed)
            },
            close: close, heroPull: $heroPulled)
    }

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
                .gesture(closeDrag.gesture)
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
                    album: item.recording.albumKey.flatMap { model.library.album($0) }, isOverlay: true,
                    closeDrag: closeDrag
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
        .offset(y: leaving ?? pulled)
        // The spring runs only when the finger lifts, so the player follows the finger without lag.
        .animation(
            pulled == 0
                ? Motion.rise.animation(from: lift.pull, to: 0, speed: lift.speed, reduceMotion: reduceMotion) : nil,
            value: pulled
        )
        // A cancelled drag reports no lift, so the player must not return at the speed of the finger before it.
        .onChange(of: pulled == 0) { _, rests in
            if !rests { lift = PullLift() }
        }
        .onChange(of: navigator.isPlayerOpen) { _, isOpen in
            if isOpen { leaving = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-overlay")
    }
}
