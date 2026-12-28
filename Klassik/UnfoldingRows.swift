import QuartzCore
import SwiftUI

/// The way of the lower edge of unfolding rows. The speed has a limit, and each way that reaches it slows down the
/// same.
struct RowSlide: Equatable {
    /// The heights of the rows that show at the end of the way, from the top.
    let heights: [CGFloat]
    /// How far the edge stands below the parent row.
    private(set) var opened: CGFloat
    /// Points per second, downwards.
    private(set) var speed: CGFloat = 0
    /// Where the edge goes. A change on the way goes on from the present place and speed.
    var opens: Bool
    private let whole: CGFloat
    private let limit: CGFloat

    /// Takes only the rows that show in the room below the parent row. Nil: there is no room, so nothing moves.
    init?(heights all: [CGFloat], room: CGFloat, opens: Bool) {
        var showing: [CGFloat] = []
        var whole: CGFloat = 0
        for height in all where whole < room {
            showing.append(height)
            whole += height
        }
        guard let lowest = showing.min(), lowest > 0 else { return nil }
        heights = showing
        self.whole = whole
        self.opens = opens
        opened = opens ? 0 : whole
        // The lowest row counts, so that each two rows are long enough to reach the limit.
        limit = Motion.topSpeed(over: lowest * CGFloat(Motion.openRows))
    }

    private var target: CGFloat { opens ? whole : 0 }

    /// The rest of the way is too short to see.
    var isAtRest: Bool { abs(target - opened) < 0.5 }

    /// The rows that stand below the parent row. The last one comes out first. A row of less than a point waits,
    /// because the list may not draw it, and then it would not see it grow.
    var indices: Range<Int> {
        let first = heights.indices.first { visibleHeight(of: $0) >= 1 } ?? heights.endIndex
        return first..<heights.endIndex
    }

    /// The part of a row that has come out, from its bottom edge.
    func visibleHeight(of index: Int) -> CGFloat {
        guard heights.indices.contains(index) else { return 0 }
        let below = heights[(index + 1)...].reduce(0, +)
        return min(max(opened - below, 0), heights[index])
    }

    mutating func advance(by time: TimeInterval) {
        // After a late frame the rows go on where they were and do not jump.
        let time = min(time, 1 / 30)
        // Small steps meet the limit at the same place at each frame rate.
        let steps = max(1, Int((time * 240).rounded(.up)))
        let step = time / Double(steps)
        for _ in 0..<steps {
            var place = opened
            var pace = speed
            Motion.spring.update(value: &place, velocity: &pace, target: target, deltaTime: step)
            let reach = limit * CGFloat(step)
            opened = min(max(opened + min(max(place - opened, -reach), reach), 0), whole)
            speed = min(max(pace, -limit), limit)
        }
    }
}

/// Calls for each frame of the screen, with the time since the last one.
@MainActor protocol FrameTicks: AnyObject {
    func start(_ tick: @escaping @MainActor (TimeInterval) -> Void)
    func stop()
}

@MainActor final class ScreenTicks: NSObject, FrameTicks {
    private var link: CADisplayLink?
    private var tick: (@MainActor (TimeInterval) -> Void)?
    private var last: CFTimeInterval?

    func start(_ tick: @escaping @MainActor (TimeInterval) -> Void) {
        stop()
        self.tick = tick
        let link = CADisplayLink(target: self, selector: #selector(frame))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        tick = nil
        last = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        let time = link.targetTimestamp - (last ?? link.timestamp)
        last = link.targetTimestamp
        tick?(time)
    }
}

/// Rows of a list that slide out from under their parent row, and back. The parent row stays still, and the rows
/// below move with the edge.
///
/// The system moves inserted rows in one short time, so a long list appears at once. Here each row is a row of the
/// list, and only its height changes. Its swipes, its menu and its hairline stay those of the list.
@MainActor @Observable
final class Unfolding {
    private enum Shown: Equatable {
        case none
        case part(Range<Int>)
        case all
    }

    /// What the parent row says. The rows follow.
    private(set) var isOpen = false
    /// The parent row lays the rows out unseen, because the way needs their heights.
    private(set) var isMeasuring = false
    private var shown = Shown.none
    private var slide: RowSlide?
    @ObservationIgnored private var heights: [Int: CGFloat] = [:]
    @ObservationIgnored private let ticks: any FrameTicks

    init(ticks: any FrameTicks = ScreenTicks()) {
        self.ticks = ticks
    }

    /// The rows that the list holds now, of `count`.
    func indices(of count: Int) -> Range<Int> {
        switch shown {
        case .none: 0..<0
        case .part(let part): part.clamped(to: 0..<count)
        case .all: 0..<count
        }
    }

    /// Nil: the whole row.
    func visibleHeight(of index: Int) -> CGFloat? { slide?.visibleHeight(of: index) }

    func toggle(reduceMotion: Bool) {
        if reduceMotion {
            withAnimation(Motion.open.animation(reduceMotion: true)) {
                isOpen.toggle()
                settle()
            }
            return
        }
        isOpen.toggle()
        if slide != nil {
            slide?.opens = isOpen
        } else if isMeasuring {
            settle()
        } else {
            heights = [:]
            isMeasuring = true
        }
    }

    /// Takes the height of one of the first `count` rows. The last one starts the motion.
    func measured(_ height: CGFloat, of index: Int, among count: Int, room: CGFloat) {
        guard isMeasuring else { return }
        heights[index] = height
        let all = (0..<count).compactMap { heights[$0] }
        guard all.count == count else { return }
        isMeasuring = false
        guard let slide = RowSlide(heights: all, room: room, opens: isOpen) else {
            settle()
            return
        }
        show(slide)
        // The motion holds this object until it ends, which it always does.
        ticks.start { self.advance(by: $0) }
    }

    /// Ends each motion at its place. New rows on the way need it, because the heights belong to the old ones.
    func settle() {
        ticks.stop()
        isMeasuring = false
        slide = nil
        shown = isOpen ? .all : .none
    }

    private func advance(by time: TimeInterval) {
        guard var slide else { return }
        slide.advance(by: time)
        withoutAnimation {
            if slide.isAtRest { settle() } else { show(slide) }
        }
    }

    private func show(_ slide: RowSlide) {
        self.slide = slide
        let part = Shown.part(slide.indices)
        // A change of the rows builds the list again, so it happens only when a row comes or goes.
        if shown != part { shown = part }
    }
}

/// The content of an unfolding row. The part above the edge of the parent row is cut off.
struct UnfoldingRow<Content: View>: View {
    let rows: Unfolding
    let index: Int
    @ViewBuilder let content: Content

    var body: some View {
        RowWindow(visible: rows.visibleHeight(of: index)) { content }
            .clipped()
    }
}

/// Shows the lower part of a row and keeps the layout of the whole one.
private struct RowWindow: SwiftUI.Layout {
    /// Nil: the whole row.
    let visible: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let row = subviews.first else { return .zero }
        let whole = row.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: whole.width, height: min(whole.height, visible ?? whole.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading,
            proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// Measures the rows in the background of their parent row, which has their width. It builds no row that the screen
/// cannot show, and nothing without a tap.
struct UnfoldingMeasure<Item: Identifiable, Row: View>: View {
    let rows: Unfolding
    let items: [Item]
    /// The page around the list. Only a tap reads its place, so a page that moves builds nothing again.
    let page: GeometryProxy
    /// The part of the parent row below this background.
    let inset: CGFloat
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        if rows.isMeasuring {
            GeometryReader { parent in
                let floor = page.frame(in: .global).maxY + page.safeAreaInsets.bottom
                let room = floor - parent.frame(in: .global).maxY - inset
                // A row is never lower than a finger needs.
                let count = min(items.count, max(1, Int((room / Measure.hitTarget).rounded(.up))))
                VStack(spacing: 0) {
                    ForEach(Array(items.prefix(count).enumerated()), id: \.element.id) { index, item in
                        row(item)
                            .onGeometryChange(for: CGFloat.self) {
                                $0.size.height
                            } action: {
                                rows.measured($0, of: index, among: count, room: room)
                            }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .hidden()
            .accessibilityHidden(true)
        }
    }
}
