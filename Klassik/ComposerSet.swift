import SwiftUI

/// The sets of a composer page that the listener opened. The page holds them, so a set stays open when its row
/// scrolls away.
@MainActor final class ComposerSets {
    private var sets: [ComposerWorks.SetID: Unfolding] = [:]

    subscript(id: ComposerWorks.SetID) -> Unfolding {
        if let known = sets[id] { return known }
        let new = Unfolding()
        sets[id] = new
        return new
    }
}

/// The row of a set, and its works as rows below it. The title stays where it is: a system disclosure group scrolls
/// the list to its new rows.
struct ComposerSet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let name: String
    let works: [WorkIndex.Work]
    /// The set is the last row of its section.
    let isLast: Bool
    let rows: Unfolding
    let page: GeometryProxy

    var body: some View {
        title
            .background {
                UnfoldingMeasure(rows: rows, items: works, page: page, inset: Layout.rowPadding) {
                    SetMemberLabel(work: $0)
                }
            }
            .onChange(of: works.map(\.id)) { rows.settle() }
        ForEach(Array(works.enumerated())[rows.indices(of: works.count)], id: \.element.id) { index, work in
            WorkLink(work: work) {
                UnfoldingRow(rows: rows, index: index) { SetMemberLabel(work: work) }
            }
            // The system arrow would stand in the middle of a row that is half out.
            .navigationLinkIndicatorVisibility(.hidden)
            .pageEdges()
            .itemSeparator(first: false, last: isLast && index == works.count - 1)
        }
    }

    private var title: some View {
        Button {
            rows.toggle(reduceMotion: reduceMotion)
        } label: {
            HStack(spacing: Layout.rowGap) {
                VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                    Text(name)
                        .typeStyle(.body)
                        .ink()
                    Text("\(works.count) works")
                        .typeStyle(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DisclosureArrow()
                    .rotationEffect(.degrees(rows.isOpen ? 90 : 0))
                    .motion(.open, value: rows.isOpen)
                    .accessibilityHidden(true)
            }
            .rowDimmed(model.rowDimming.dims(works))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(rows.isOpen ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("set")
    }
}

/// A work of a set. It holds the insets of its row, so that they slide with the text.
private struct SetMemberLabel: View {
    let work: WorkIndex.Work

    var body: some View {
        DisclosureRow { WorkRowLabel(work: work) }
            .padding(.leading, Layout.setMemberLeading - Layout.centredEdge)
            .padding(.vertical, Layout.rowPadding)
    }
}
