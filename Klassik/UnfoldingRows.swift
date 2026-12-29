import QuartzCore
import SwiftUI

/// The lower edge of unfolding rows, as the way below their parent row. Its speed has a limit, and each way that
/// reaches it slows down the same.
struct RowEdge: Equatable {
    var place: CGFloat
    /// Points per second, downwards.
    private(set) var speed: CGFloat = 0

    /// The rest of the way is too short to see, and the edge does not pass its target at speed.
    func rests(at target: CGFloat, limit: CGFloat) -> Bool {
        abs(target - place) < 0.5 && abs(speed) < limit / 10
    }

    /// Each call can name a new target or limit. The edge goes on from its present place and speed.
    mutating func advance(by time: TimeInterval, to target: CGFloat, limit: CGFloat) {
        // After a late frame the rows go on where they were and do not jump.
        let time = min(time, 1 / 30)
        // Small steps meet the limit at the same place at each frame rate.
        let steps = max(1, Int((time * 240).rounded(.up)))
        let step = time / Double(steps)
        for _ in 0..<steps {
            var next = place
            var pace = speed
            Motion.spring.update(value: &next, velocity: &pace, target: target, deltaTime: step)
            let reach = limit * CGFloat(step)
            place = max(place + min(max(next - place, -reach), reach), 0)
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
/// list, and only the top one that is half out has another height. A row that is whole is a plain row of the system.
///
/// Only the rows that fill the screen move. The others join out of sight.
@MainActor @Observable
final class Unfolding {
    struct Rows: Equatable {
        let ids: [String]
        /// The height of a row whose title takes one line, at the present text size. It sets the one speed limit, and
        /// it stands for the height of a row that the list has not built yet.
        let height: CGFloat
    }

    private enum Phase {
        case rest, slide, fade
    }

    /// What the parent row says. The rows follow.
    private(set) var isOpen = false
    /// Below 1 only while Reduce Motion fades the rows.
    private(set) var opacity: Double = 1
    /// The list holds the rows before `end`, without the `gap`: its rows are still under the row above them.
    private var end = 0
    private var gap = 0..<0
    /// The row that is half out, and how much of it shows. Only this row reads `visible`, so a frame draws only it.
    private var partial: String?
    private var visible: CGFloat = 0

    /// The room on the screen below the parent row.
    @ObservationIgnored var room: CGFloat = 0
    @ObservationIgnored private var rows = Rows(ids: [], height: 0)
    @ObservationIgnored private var heights: [String: CGFloat] = [:]
    @ObservationIgnored private var phase = Phase.rest
    /// The rows from `lower` to `end` move. The ones before `lower` are out.
    @ObservationIgnored private var lower = 0
    @ObservationIgnored private var edge = RowEdge(place: 0)
    @ObservationIgnored private let ticks: any FrameTicks

    init(ticks: any FrameTicks = ScreenTicks()) {
        self.ticks = ticks
    }

    /// The rows that the list holds now.
    func shown<Item>(of items: [Item]) -> [Item] {
        let last = min(end, items.count)
        let under = gap.clamped(to: 0..<last)
        if last == items.count, under.isEmpty { return items }
        return Array(items[..<under.lowerBound] + items[under.upperBound..<last])
    }

    /// How much of a row shows, from its bottom edge. Nil: the whole row.
    func part(of id: String) -> CGFloat? { partial == id ? visible : nil }

    /// Opens or closes the rows. A motion on its way turns round from its present place and speed.
    func toggle(_ rows: Rows, reduceMotion: Bool) {
        change(to: rows)
        isOpen.toggle()
        guard phase == .rest else { return }
        if reduceMotion {
            phase = .fade
            opacity = isOpen ? 0 : 1
            end = .max
        } else {
            phase = .slide
            slide(from: 0, to: cover(from: 0))
        }
        // The motion holds this object until it ends, which it always does.
        ticks.start { self.advance(by: $0) }
    }

    /// New rows or a new text size. A motion goes on from its present edge and speed.
    func change(to rows: Rows) {
        guard rows != self.rows else { return }
        change { self.rows = rows }
    }

    /// Takes the height of a row from the list.
    func measured(_ height: CGFloat, of id: String) {
        guard heights[id] != height else { return }
        change { heights[id] = height }
    }

    /// Ends a motion at its place, for a listener who turns Reduce Motion on.
    func settle() {
        ticks.stop()
        phase = .rest
        lower = 0
        end = isOpen ? .max : 0
        gap = 0..<0
        partial = nil
        opacity = 1
    }

    private func change(_ apply: () -> Void) {
        let above = height(before: lower)
        apply()
        guard phase == .slide else { return }
        // The rows that were out have another height, so the edge counts from the parent row to stay in its place.
        if height(before: lower) != above || lower > rows.ids.count {
            edge.place += above
            lower = 0
        }
        end = min(end, rows.ids.count)
        withoutAnimation { show() }
    }

    private func height(of index: Int) -> CGFloat { heights[rows.ids[index]] ?? rows.height }

    private func height(before index: Int) -> CGFloat {
        (0..<min(index, rows.ids.count)).reduce(0) { $0 + height(of: $1) }
    }

    /// The end of the rows from `first` that fill the room. One row always moves.
    private func cover(from first: Int) -> Int {
        var last = first
        var filled = height(before: first)
        while last < rows.ids.count, last == first || filled < room {
            filled += height(of: last)
            last += 1
        }
        return last
    }

    private func slide(from first: Int, to last: Int) {
        lower = first
        end = last
        edge = RowEdge(place: isOpen ? 0 : height(before: end) - height(before: lower))
        show()
    }

    private func advance(by time: TimeInterval) {
        withoutAnimation {
            switch phase {
            case .rest: break
            case .fade:
                opacity = min(max(opacity + (isOpen ? time : -time) / Motion.reducedDuration, 0), 1)
                if opacity == (isOpen ? 1 : 0) { settle() }
            case .slide:
                let target = isOpen ? height(before: end) - height(before: lower) : 0
                let limit = Motion.topSpeed(over: rows.height * CGFloat(Motion.openRows))
                edge.advance(by: time, to: target, limit: limit)
                if edge.rests(at: target, limit: limit) { arrive() } else { show() }
            }
        }
    }

    /// A page that scrolled during the motion can show the edge at its end. Then the next rows slide out from under
    /// the last one, and a close takes them back first.
    private func arrive() {
        if isOpen, end < rows.ids.count, height(before: end) < room {
            slide(from: end, to: cover(from: end))
        } else if !isOpen, lower > 0 {
            slide(from: 0, to: lower)
        } else {
            settle()
        }
    }

    /// Fills the way to the edge with rows from the bottom.
    private func show() {
        var rest = edge.place
        var first = end
        while first > lower, rest >= height(of: first - 1) {
            first -= 1
            rest -= height(of: first)
        }
        var part: String?
        // The list may not draw a row of less than a point, and then it would not see it grow.
        if rest >= 1, lower < end {
            if first > lower {
                first -= 1
            } else {
                // Rows went away on the way. Empty room under the parent row keeps the edge in its place.
                rest += height(of: first)
            }
            part = rows.ids[first]
        }
        // A change of these builds the list again, so it happens only when a row comes or goes.
        if gap != lower..<first { gap = lower..<first }
        if partial != part { partial = part }
        if part != nil { visible = rest }
    }
}

/// The label of an unfolding row. The part above the edge of the parent row is cut off.
///
/// A list cannot cut the insets of a row. So `padding` stands for them in the row that is half out, whose own vertical
/// insets are 0. That row also draws its own arrow, which `unfoldingLink` asks for: the arrow of the system would hold
/// the row open at its own height.
struct UnfoldingLabel<Content: View>: View {
    let rows: Unfolding
    let id: String
    let padding: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        let part = rows.part(of: id)
        RowWindow(visible: part) {
            HStack(spacing: Layout.rowGap) {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        rows.measured($0 + 2 * padding, of: id)
                    }
                if part != nil { DisclosureArrow().accessibilityHidden(true) }
            }
            .padding(.vertical, part == nil ? 0 : padding)
        }
        .clipped()
        .opacity(rows.opacity)
    }
}

extension View {
    /// The link around an `UnfoldingLabel`. Only a row that is whole has the arrow of the system.
    func unfoldingLink(_ rows: Unfolding, id: String) -> some View {
        navigationLinkIndicatorVisibility(rows.part(of: id) == nil ? .automatic : .hidden)
    }
}

/// Shows the lower part of a row and keeps the layout of the whole one.
private struct RowWindow: SwiftUI.Layout {
    /// Nil: the whole row.
    let visible: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let row = subviews.first else { return .zero }
        let whole = row.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: whole.width, height: visible ?? whole.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading,
            proposal: ProposedViewSize(width: bounds.width, height: nil))
    }

    /// The baselines of a cut row lie above its bounds. A cell that aligns to them is higher than the visible part.
    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
        guard visible == nil else { return nil }
        return subviews.first?.dimensions(in: ProposedViewSize(width: bounds.width, height: nil))[explicit: guide]
    }
}
