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
    /// The page around the list. Only a move of the title reads its place, so a page that moves builds nothing again.
    let page: GeometryProxy
    @ScaledMetric(relativeTo: .body) private var titleLine = TypeStyle.body.size * TypeStyle.body.lineHeight
    @ScaledMetric(relativeTo: .footnote) private var detailLine =
        TypeStyle.footnote.size * TypeStyle.footnote.lineHeight
    @ScaledMetric(space: .inGroup) private var gap: CGFloat

    var body: some View {
        title
            .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .global).maxY
            } action: { bottom in
                let floor = page.frame(in: .global).maxY + page.safeAreaInsets.bottom
                rows.room = floor - bottom - Layout.rowPadding
            }
            .onChange(of: content) { _, content in rows.change(to: content) }
            .onChange(of: reduceMotion) { rows.settle() }
        ForEach(rows.shown(of: works)) { work in
            SetMember(work: work, rows: rows)
                .itemSeparator(first: false, last: isLast && work.id == works.last?.id)
        }
    }

    private var content: Unfolding.Rows {
        Unfolding.Rows(ids: works.map(\.id), height: titleLine + gap + detailLine + 2 * Layout.rowPadding)
    }

    private var title: some View {
        Button {
            rows.toggle(content, reduceMotion: reduceMotion)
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

/// A work of a set.
private struct SetMember: View {
    let work: WorkIndex.Work
    let rows: Unfolding

    var body: some View {
        let inset = rows.part(of: work.id) == nil ? Layout.rowPadding : 0
        WorkLink(work: work) {
            UnfoldingLabel(rows: rows, id: work.id, padding: Layout.rowPadding) { WorkRowLabel(work: work) }
        }
        .unfoldingLink(rows, id: work.id)
        .padding(.leading, Layout.setMemberLeading - Layout.centredEdge)
        .pageEdges(top: inset, bottom: inset)
    }
}
