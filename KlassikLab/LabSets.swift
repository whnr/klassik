import Observation
import SwiftUI

/// A made-up work.
struct LabWork: Identifiable, Hashable {
    let id: Int
    let title: String
    let detail: String
}

/// A row of the page: one work, or a set that opens.
struct LabSetRow: Identifiable {
    let id: Int
    let title: String
    let works: [LabWork]

    var isSet: Bool { works.count > 1 }

    /// Sets of 5, 20 and 104 works between plain rows.
    static let all: [LabSetRow] = {
        let plan: [(title: String, work: String, count: Int)] = [
            ("Overture", "Overture in D major", 1),
            ("Five Evening Songs", "Evening Song", 5),
            ("Serenade", "Serenade in G major", 1),
            ("Twenty Preludes", "Prelude", 20),
            ("Fantasia", "Fantasia in F minor", 1),
            ("The Symphonies", "Symphony", 104),
            ("Rondo", "Rondo in A major", 1),
            ("Nocturne", "Nocturne in E flat major", 1),
            ("Requiem", "Requiem in C minor", 1),
        ]
        return plan.enumerated().map { index, entry in
            let works = (1...entry.count).map { number in
                LabWork(
                    id: index * 1000 + number, title: entry.count == 1 ? entry.work : workTitle(entry.work, number),
                    detail: "Composed \(1780 + number % 40), \(number % 7 + 2) recordings")
            }
            return LabSetRow(id: index, title: entry.title, works: works)
        }
    }()

    /// Each fourth title takes two lines, so the rows of a set have different heights.
    private static func workTitle(_ work: String, _ number: Int) -> String {
        number.isMultiple(of: 4)
            ? "\(work) No. \(number) in B flat major, with a long name that needs a second line"
            : "\(work) No. \(number) in C major"
    }
}

/// The open sets of one list. Only the sets read them, so a tap does not build the plain rows again.
@MainActor @Observable final class LabOpenSets {
    private var ids: Set<Int> = []

    subscript(id: Int) -> Bool {
        get { ids.contains(id) }
        set {
            if newValue { ids.insert(id) } else { ids.remove(id) }
        }
    }
}

/// One list three times, to feel how a set opens.
struct LabSetsView: View {
    private enum Way: String, CaseIterable, Identifiable {
        case system = "iOS"
        // "iOS, slower spring" does not fit a third of the width.
        case systemSpring = "iOS, slower"
        case drawing = "Drawing"

        var id: Self { self }
    }

    @State private var way = Way.system

    var body: some View {
        VStack(spacing: 0) {
            Picker("Motion", selection: $way) {
                ForEach(Way.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, LabSetMetrics.edge)
            .padding(.vertical, LabSetMetrics.rowPadding)
            // Each case has its own list, so each way starts with closed sets.
            switch way {
            case .system: LabSystemSets(slower: false)
            case .systemSpring: LabSystemSets(slower: true)
            case .drawing: LabDrawnSets()
            }
        }
        .navigationTitle("Opening a set")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: LabWork.self) { Text($0.title).padding() }
    }
}

/// The row sizes of Klassik, which the Lab does not link.
private enum LabSetMetrics {
    static let edge: CGFloat = 16
    static let rowPadding: CGFloat = 11.3
    static let lineGap: CGFloat = 5.4
    /// How far the drawing moves the works of a set in.
    static let indent: CGFloat = 24

    /// The motion `open` of Klassik.
    static func openMotion(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.15) : .spring(.smooth)
    }
}

/// The two lines of a work row and of a set row.
private struct LabSetLines: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: LabSetMetrics.lineGap) {
            Text(title).font(.body)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.leading)
    }
}

extension View {
    /// Native swipe actions that do nothing.
    fileprivate func labSwipes() -> some View {
        swipeActions(edge: .trailing) {
            Button("Favourite", systemImage: "star") {}.tint(.orange)
        }
        .swipeActions(edge: .leading) {
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {}.tint(.indigo)
        }
    }
}

// MARK: - iOS

/// The list and the disclosure of iOS, as in Klassik.
private struct LabSystemSets: View {
    let slower: Bool
    @State private var openSets = LabOpenSets()

    var body: some View {
        List(LabSetRow.all) { row in
            if row.isSet {
                LabSystemSet(row: row, slower: slower, openSets: openSets)
            } else {
                ForEach(row.works) { LabSystemWork(work: $0) }
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
    }
}

private struct LabSystemSet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let row: LabSetRow
    let slower: Bool
    @Bindable var openSets: LabOpenSets

    var body: some View {
        DisclosureGroup(isExpanded: slower ? slowerExpansion : $openSets[row.id]) {
            ForEach(row.works) { LabSystemWork(work: $0) }
        } label: {
            LabSetLines(title: row.title, detail: "\(row.works.count) works")
                .accessibilityElement(children: .combine)
                .accessibilityValue(openSets[row.id] ? "Expanded" : "Collapsed")
        }
        .listRowInsets(LabSystemWork.insets)
    }

    /// The change carries the animation itself, so it also wins over one that the disclosure sets.
    private var slowerExpansion: Binding<Bool> {
        let sets = openSets
        let id = row.id
        let animation = LabSetMetrics.openMotion(reduceMotion: reduceMotion)
        return Binding(
            get: { sets[id] },
            set: { isOpen in withAnimation(animation) { sets[id] = isOpen } })
    }
}

private struct LabSystemWork: View {
    static let insets = EdgeInsets(
        top: LabSetMetrics.rowPadding, leading: LabSetMetrics.edge, bottom: LabSetMetrics.rowPadding,
        trailing: LabSetMetrics.edge)
    let work: LabWork

    var body: some View {
        NavigationLink(value: work) { LabSetLines(title: work.title, detail: work.detail) }
            .labSwipes()
            .listRowInsets(Self.insets)
    }
}

// MARK: - Drawing

/// The motion of the drawing: each work of a set grows from no height and fades in, all at the same time.
private struct LabDrawnSets: View {
    @State private var openSets = LabOpenSets()

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(LabSetRow.all) { row in
                    if row.isSet {
                        LabDrawnSet(row: row, openSets: openSets)
                    } else {
                        ForEach(row.works) { work in
                            LabDrawnWork(work: work, indent: 0)
                                .overlay(alignment: .top) { LabHairline(indent: 0) }
                        }
                    }
                }
            }
        }
        .swipeActionsContainer()
    }
}

/// A set and its works. The works stay in the page while the set is closed, with no height. So a tap during the
/// motion only changes the goal of the same rows, and no row can show twice. The price: the lazy stack builds all
/// works of a set at once, as soon as the set comes near the screen.
private struct LabDrawnSet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let row: LabSetRow
    let openSets: LabOpenSets

    var body: some View {
        let isOpen = openSets[row.id]
        VStack(spacing: 0) {
            Button {
                withAnimation(LabSetMetrics.openMotion(reduceMotion: reduceMotion)) { openSets[row.id].toggle() }
            } label: {
                HStack {
                    LabSetLines(title: row.title, detail: "\(row.works.count) works")
                    Spacer(minLength: 0)
                    LabChevron()
                        .foregroundStyle(.tint)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
            }
            .buttonStyle(LabRowStyle(indent: 0))
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            .overlay(alignment: .top) { LabHairline(indent: 0) }
            VStack(spacing: 0) {
                ForEach(row.works) { work in
                    LabReveal(progress: isOpen ? 1 : 0, inOneStep: reduceMotion) {
                        LabDrawnWork(work: work, indent: LabSetMetrics.indent)
                    }
                    .overlay(alignment: .top) { LabHairline(indent: LabSetMetrics.indent) }
                    .clipped()
                }
            }
            .opacity(isOpen ? 1 : 0)
            .allowsHitTesting(isOpen)
            .accessibilityHidden(!isOpen)
        }
    }
}

/// Gives its one row a part of the height of the row. The row keeps its size and its centre, so the letters do not
/// stretch.
struct LabReveal: Layout {
    /// 0 is closed and 1 is open.
    var progress: CGFloat
    /// Reduce Motion: the space comes before the fade and goes after it, and nothing moves during the fade.
    let inOneStep: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    /// The shown part of the height. A spring that turns back can pass its ends for a moment.
    var share: CGFloat {
        if inOneStep { return progress > 0 ? 1 : 0 }
        return min(max(progress, 0), 1)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let row = subviews.first else { return .zero }
        let size = row.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * share)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
            proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

private struct LabDrawnWork: View {
    let work: LabWork
    let indent: CGFloat

    var body: some View {
        NavigationLink(value: work) {
            HStack {
                LabSetLines(title: work.title, detail: work.detail)
                Spacer(minLength: 0)
                LabChevron().foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(LabRowStyle(indent: indent))
        .labSwipes()
    }
}

/// A row that fills the width and turns grey under the finger. A scroll view has no row style of its own.
private struct LabRowStyle: ButtonStyle {
    let indent: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, LabSetMetrics.rowPadding)
            .padding(.leading, LabSetMetrics.edge + indent)
            .padding(.trailing, LabSetMetrics.edge)
            .background(configuration.isPressed ? Color(.systemFill) : Color.clear)
            .contentShape(.rect)
    }
}

private struct LabChevron: View {
    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .accessibilityHidden(true)
    }
}

private struct LabHairline: View {
    let indent: CGFloat

    var body: some View {
        Divider().padding(.leading, LabSetMetrics.edge + indent)
    }
}
