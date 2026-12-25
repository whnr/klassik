// swift-format-ignore-file
import SwiftUI

/// The timeline on the screen edge while something plays, and its scrub label. `TimelineBar` holds
/// the geometry and `TimelineTouch` decides what a touch does; this view draws and forwards.
struct TimelineBarView: View {
    @Environment(AppModel.self) private var model
    let side: TimelineSide
    @State private var touch = TimelineTouch.undecided
    /// True while a finger is down. It turns false on a cancel too, which ends the touch without `onEnded`.
    @GestureState private var isTouching = false
    /// The place under the finger while it scrubs. The bar draws it, and the music moves there when the finger
    /// lifts, so the movement does not restart for every step of the drag.
    @State private var scrubbed: TimelineBar.Place?
    @State private var finger = 0.0
    @State private var labelHeight = 0.0

    /// The width that takes a touch. It stays clear of the toolbar buttons and the row content, which start
    /// `Space.l` from the edge.
    static let touchWidth = Measure.timeline + Space.m.points

    var body: some View {
        let player = model.playback
        GeometryReader { proxy in
            let bar = TimelineBar(durations: player.segments, height: proxy.size.height, gap: Space.xxs.points)
            let shown = scrubbed ?? player.movement.map { TimelineBar.Place(movement: $0, seconds: player.position) }
            let played = shown.map { bar.played(movement: $0.movement, position: $0.seconds) } ?? []
            ZStack(alignment: side == .right ? .topTrailing : .topLeading) {
                if let scrubbed {
                    label(scrubbed)
                        .frame(
                            maxWidth: proxy.size.width * Layout.scrubLabelWidth,
                            alignment: side == .right ? .trailing : .leading
                        )
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: Double.self) {
                            Double($0.size.height)
                        } action: {
                            labelHeight = $0
                        }
                        .offset(
                            y: TimelineBar.labelCentre(
                                finger: finger, labelHeight: labelHeight, top: 0,
                                floor: proxy.size.height - Space.s.points) - labelHeight / 2
                        )
                        .padding(side == .right ? .trailing : .leading, Layout.scrubLabelEdge)
                        .allowsHitTesting(false)
                }
                touchable(
                    segments(of: bar, played: played)
                    .frame(width: Self.touchWidth, height: proxy.size.height, alignment: alignment)
                    .task(id: "\(proxy.size.height)|\(player.segments.count)") {
                        guard let share = Self.pinnedScrub else { return }
                        finger = share * proxy.size.height
                        scrubbed = bar.place(at: finger)
                    }
                    .contentShape(.rect), on: bar)
                    .onChange(of: isTouching) { _, touching in
                        SwipeProbe.shared?.note("timeline drag isTouching=\(touching)")
                        // A cancelled touch performs nothing, and its decision must not carry into the next touch.
                        if !touching {
                            touch = .undecided
                            scrubbed = nil
                        }
                    }
                    .onChange(of: scrubbed != nil) { _, scrubbing in
                        model.isScrubbing = scrubbing
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Timeline")
                    .accessibilityValue(accessibilityValue)
                    .accessibilityHint("Swipe up or down to play the next or the previous movement.")
                    .accessibilityAdjustableAction(adjust)
                    .accessibilityIdentifier("timeline")
            }
            .coordinateSpace(name: "timeline")
            .frame(
                width: proxy.size.width, height: proxy.size.height,
                alignment: side == .right ? .topTrailing : .topLeading)
        }
    }

    /// The UI walk pins a scrub with `-pinScrub <share of the bar height>`. A screenshot cannot wait for a finger
    /// that is down, and the label goes away when the finger lifts.
    private static var pinnedScrub: Double? {
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-pinScrub"), arguments.indices.contains(index + 1) {
                return Double(arguments[index + 1])
            }
        #endif
        return nil
    }

    private var alignment: Alignment { side == .right ? .trailing : .leading }

    private func segments(of bar: TimelineBar, played: [Double]) -> some View {
        ZStack(alignment: .top) {
            ForEach(bar.segments.indices, id: \.self) { index in
                let segment = bar.segments[index]
                let shape = shape(first: index == 0)
                shape.fill(Palette.timelineUnplayed)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Palette.timelinePlayed)
                            .frame(height: segment.height * (played.indices.contains(index) ? played[index] : 0))
                    }
                    .clipShape(shape)
                    .frame(height: segment.height)
                    .offset(y: segment.top)
            }
        }
        .frame(width: Measure.timeline)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// Flush with the screen edge, round on the content side. The first segment grows out of the edge.
    private func shape(first: Bool) -> UnevenRoundedRectangle {
        let top = first ? Measure.timelineCap : Radius.xs
        return side == .right
            ? UnevenRoundedRectangle(
                topLeadingRadius: top, bottomLeadingRadius: Radius.xs, bottomTrailingRadius: 0, topTrailingRadius: 0)
            : UnevenRoundedRectangle(
                topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: Radius.xs, topTrailingRadius: top)
    }

    /// Two lines keep the movement above its elapsed time and total duration.
    private func label(_ place: TimelineBar.Place) -> some View {
        let durations = model.playback.segments
        let duration = durations.indices.contains(place.movement) ? durations[place.movement] : 0
        return VStack(alignment: .leading, spacing: 0) {
            Text(title(of: place.movement))
                .foregroundStyle(Palette.textPrimary)
            Text("\(PlaybackProgress.time(place.seconds)) / \(PlaybackProgress.time(duration))")
                .foregroundStyle(Palette.textSecondary)
        }
        .typeStyle(.body)
        .padding(.vertical, Layout.scrubLabelVertical)
        .padding(.horizontal, Layout.scrubLabelHorizontal)
        .background {
            RoundedRectangle(cornerRadius: Layout.scrubLabelCorner)
                .fill(Palette.backgroundElevated)
                .shadow(
                    color: .black.opacity(Layout.scrubLabelShadowOpacity), radius: Layout.scrubLabelShadow / 2,
                    y: Layout.scrubLabelShadowY)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func touchable(_ content: some View, on bar: TimelineBar) -> some View {
        if SwipeProbe.usesTimelineFix {
            content.gesture(
                TimelineTouchGesture(
                    scrub: { y in
                        SwipeProbe.shared?.note("timeline fix scrubs at \(y)")
                        finger = y
                        scrubbed = bar.place(at: y)
                    },
                    end: { touch, y, dx in
                        SwipeProbe.shared?.note("timeline fix ended \(touch) dx=\(dx)")
                        perform(touch.end(at: bar.place(at: y), dx: dx))
                        scrubbed = nil
                    },
                    cancel: {
                        SwipeProbe.shared?.note("timeline fix cancelled")
                        scrubbed = nil
                    }))
        } else {
            content.gesture(drag(on: bar))
        }
    }

    private func drag(on bar: TimelineBar) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline"))
            .updating($isTouching) { _, state, _ in state = true }
            .onChanged { value in
                touch = touch.moved(dx: value.translation.width, dy: value.translation.height)
                SwipeProbe.shared?.note("timeline drag changed \(touch) \(value.translation)")
                if touch == .scrub {
                    finger = value.location.y
                    scrubbed = bar.place(at: value.location.y)
                }
            }
            .onEnded { value in
                let action = touch.moved(dx: value.translation.width, dy: value.translation.height)
                    .end(at: bar.place(at: value.location.y), dx: value.translation.width)
                SwipeProbe.shared?.note("timeline drag ended \(touch) \(value.translation)")
                touch = .undecided
                perform(action)
                scrubbed = nil
            }
    }

    private func perform(_ action: TimelineTouch.Action) {
        let player = model.playback
        switch action {
        case .nothing: break
        case .play(let movement): play(movement)
        case .seek(let place): player.seek(movement: place.movement, to: place.seconds)
        }
    }

    private func play(_ movement: Int) {
        let player = model.playback
        guard let item = player.item, item.recording.songs.indices.contains(movement) else { return }
        player.play(item, from: movement)
    }

    /// VoiceOver moves by whole movements, as a tap does.
    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        guard let movement = model.playback.movement else { return }
        switch direction {
        case .increment: play(movement + 1)
        case .decrement: play(movement - 1)
        @unknown default: break
        }
    }

    private func title(of movement: Int) -> String {
        model.playback.nowPlayingText(of: movement)?.title ?? ""
    }

    private var accessibilityValue: String {
        let player = model.playback
        guard let movement = player.movement, let recording = player.recording else { return "" }
        return L(
            "Movement \(movement + 1) of \(recording.songs.count), \(title(of: movement)), \(PlaybackProgress.time(player.position))"
        )
    }
}
