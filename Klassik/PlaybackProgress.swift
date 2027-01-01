import SwiftUI
import UIKit

/// How far the playing movement has played.
struct PlaybackProgress: View {
    let player: PlaybackSession
    /// The listening notes of the movement, as marks on the bar.
    var notes: [ListeningNote] = []
    /// The note being written: its range shows on the bar before Save.
    var draft: NoteDraft?
    var jump: (ListeningNote) -> Void = { _ in }
    @ScaledMetric(space: .xs) private var lineGap: CGFloat

    var body: some View {
        Group {
            if let progress = player.progress {
                PositionBar(
                    player: player, elapsed: progress.elapsed, duration: progress.duration, notes: notes, draft: draft,
                    jump: jump
                )
                .id(progress.movement)
                .padding(.vertical, lineGap)
            }
        }
        // A container keeps the identifiers of its children, such as the position bar.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("playback-progress")
    }

    static func times(_ elapsed: Double, of duration: Double) -> some View {
        HStack {
            Text(time(elapsed))
            Spacer()
            Text("−" + time(max(duration - elapsed, 0)))
        }
        .typeStyle(.caption1)
        .foregroundStyle(Palette.textSecondary)
    }

    /// The times, or the slow-connection line in their place (ADR 0060). Hidden copies of both messages reserve
    /// their wrapped height at every width and text size, so the controls never move when the line appears.
    static func under(_ elapsed: Double, of duration: Double, line: String?, offlineLine: String? = nil) -> some View {
        ZStack {
            Text(SlowConnectionLine.startText).hidden()
            Text(SlowConnectionLine.resumeText).hidden()
            if let offlineLine {
                Text(offlineLine).hidden()
                Text(verbatim: RowDimming.spoken).hidden()
            }
            times(elapsed, of: duration)
                .opacity(line == nil ? 1 : 0)
                .accessibilityHidden(line != nil)
            if let line {
                Text(line)
                    .typeStyle(.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityIdentifier("slow-connection")
            }
        }
        .typeStyle(.caption1)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    static func time(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded()).localizedTime(seconds >= 3600 ? .hourMinuteSecond : .minuteSecond)
    }
}

/// The position in the current movement: a bar with no handle, as specimen player.html `.mv-bar`. A drag moves
/// playback when the finger lifts, so the movement does not restart for every step of the drag.
private struct PositionBar: View {
    @Environment(AppModel.self) private var model
    let player: PlaybackSession
    let elapsed: Double
    let duration: Double
    /// The saved notes. The marks and the room come from `drawn`, which holds the draft too.
    let notes: [ListeningNote]
    let draft: NoteDraft?
    let jump: (ListeningNote) -> Void
    @State private var scrub = PositionScrub()
    @State private var width = 0.0
    /// Where the finger touched the bar.
    @State private var touched = CGPoint.zero
    @ScaledMetric(space: .xs) private var lineGap: CGFloat

    var body: some View {
        let shown = min(scrub.shown(elapsed: elapsed), duration)
        VStack(alignment: .leading, spacing: lineGap) {
            bar(shown)
            PlaybackProgress.under(
                shown, of: duration, line: player.slowLine, offlineLine: model.immediateOffline.stopLine)
            if let quality = player.qualityLine {
                Text(quality)
                    .typeStyle(.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("audio-quality")
            }
        }
        .onChange(of: elapsed) { _, now in scrub.observe(elapsed: now) }
        // A new movement replaces this bar while a finger holds it.
        .onDisappear { stopScrubbing() }
    }

    private func stopScrubbing() {
        scrub.cancel()
        if model.isScrubbing { model.isScrubbing = false }
    }

    private func bar(_ shown: Double) -> some View {
        let drawn = ListeningNotes.shown(notes, draft: draft)
        let lanes = ListeningNotes.lanes(drawn.notes, reach: reach)
        let room = ListeningNotes.room(drawn.notes, duration: duration, width: width)
        return ZStack(alignment: .leading) {
            Capsule().fill(Palette.fillStandard)
            Capsule().fill(Palette.tint)
                .frame(width: width * PositionScrub.share(shown, of: duration))
        }
        .frame(height: Layout.positionBar)
        .overlay(alignment: .topLeading) { marks(drawn.notes, draft: drawn.draft, lanes: lanes) }
        .onGeometryChange(for: Double.self) {
            Double($0.size.width)
        } action: {
            width = $0
        }
        // The touch area is the height of a system slider, plus the marks above it so that they stay tappable.
        // The layout keeps the thin bar and the room of the marks, so they never cover the text above.
        .padding(.vertical, -Layout.positionBarInset)
        .modifier(NoteRoom(notes: drawn.notes, duration: duration))
        .contentShape(.rect)
        .gesture(
            OwnedTouch { state, point in
                let place = PositionScrub.seconds(at: point.x, width: width, duration: duration)
                switch state {
                case .began, .changed:
                    if state == .began { touched = point }
                    if !model.isScrubbing { model.isScrubbing = true }
                    scrub.drag(to: place)
                case .ended:
                    model.isScrubbing = false
                    let top = room - Layout.positionBarInset
                    if let note = tapped(from: touched, to: point, above: top, in: drawn), note.id != drawn.draft {
                        scrub.cancel()
                        jump(note)
                        return
                    }
                    scrub.drag(to: place)
                    if let target = scrub.release() { player.seek(to: target) }
                default:
                    stopScrubbing()
                }
            }
        )
        .padding(.vertical, Layout.positionBarInset)
        .accessibilityRepresentation {
            Slider(
                value: Binding(get: { shown }, set: { player.seek(to: $0) }),
                in: 0...max(duration, 1))
        }
        .accessibilityLabel("Position")
        .accessibilityValue(PlaybackProgress.time(shown))
        .accessibilityIdentifier("position")
    }
}

extension PositionBar {
    /// A note mark is this many seconds wide on the bar.
    private var reach: Double { ListeningNotes.reach(width: width, duration: duration) }

    /// Dots for moments and lines for spans above the bar. Notes that overlap stack in lanes.
    /// The mark of the note being written is a thin outline of the same size and place, as specimen `.draft`.
    private func marks(_ notes: [ListeningNote], draft: UUID?, lanes: [UUID: Int]) -> some View {
        let pitch = -Layout.noteDotTop
        return ZStack(alignment: .topLeading) {
            ForEach(notes) { note in
                let outline = note.id == draft
                let lift = pitch * CGFloat(lanes[note.id] ?? 0)
                let from = CGFloat(width * PositionScrub.share(note.at, of: duration))
                if let end = note.end {
                    let to = CGFloat(width * PositionScrub.share(end, of: duration))
                    mark(Capsule(), outline: outline)
                        .frame(width: ListeningNotes.spanWidth(from: from, to: to), height: Layout.noteSpan)
                        .position(x: (from + to) / 2, y: Layout.noteSpanTop + Layout.noteSpan / 2 - lift)
                } else {
                    mark(Circle(), outline: outline)
                        .frame(width: Layout.noteDot, height: Layout.noteDot)
                        .position(x: from, y: Layout.noteDotTop + Layout.noteDot / 2 - lift)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A saved mark is filled; the mark of the note being written is a thin outline in the tint.
    @ViewBuilder private func mark(_ shape: some InsettableShape, outline: Bool) -> some View {
        if outline {
            shape.strokeBorder(Palette.tint, lineWidth: Layout.noteDraftLine)
        } else {
            shape.fill(Palette.textSecondary)
        }
    }

    /// The note of a tap above the bar, where the marks are. A tap or a drag on the bar itself scrubs.
    /// `top` is the distance from the top of the touch area to the top of the bar.
    private func tapped(
        from start: CGPoint, to end: CGPoint, above top: CGFloat, in drawn: (notes: [ListeningNote], draft: UUID?)
    ) -> ListeningNote? {
        let still = max(abs(end.x - start.x), abs(end.y - start.y)) <= Layout.noteDot
        guard still, start.y < top else { return nil }
        return ListeningNotes.note(
            atX: start.x, rise: top - start.y, in: drawn.notes, width: width,
            duration: duration)
    }
}

/// Takes a touch at once and keeps it until the finger lifts, wherever it moves. The scroll of the page and the pull
/// of the player wait for a movement, and UIKit lets neither begin after this one.
private struct OwnedTouch: UIGestureRecognizerRepresentable {
    let changed: (UIGestureRecognizer.State, CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0
        return press
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        changed(recognizer.state, context.converter.localLocation)
    }
}

/// Room above the playback bar for its note lanes. The room comes from the width that the layout proposes, so the
/// row has its final height in the first pass and does not grow when the bar learns its width.
struct NoteRoom: ViewModifier {
    let notes: [ListeningNote]
    let duration: Double

    func body(content: Content) -> some View {
        Room(notes: notes, duration: duration) { content }
    }

    private struct Room: SwiftUI.Layout {
        let notes: [ListeningNote]
        let duration: Double

        func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
            guard let bar = subviews.first else { return .zero }
            let size = bar.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            let room = ListeningNotes.room(notes, duration: duration, width: size.width)
            return CGSize(width: size.width, height: size.height + room)
        }

        func placeSubviews(
            in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()
        ) {
            subviews.first?.place(
                at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading,
                proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}
