import SwiftUI

/// The sets of a composer page that the listener opened. The page holds them, so a set stays open when its row
/// scrolls away. Only the rows of the sets read them, so a tap does not sort the works of the page again.
@MainActor @Observable final class OpenSets {
    private var ids: Set<ComposerWorks.SetID> = []

    subscript(id: ComposerWorks.SetID) -> Bool {
        get { ids.contains(id) }
        set {
            if newValue { ids.insert(id) } else { ids.remove(id) }
        }
    }
}

/// The row of a set, and its works as rows of the list below it.
///
/// The motion, the arrow and the indentation of the works are those of the system. The list can also scroll to its new
/// rows.
struct ComposerSet: View {
    @Environment(AppModel.self) private var model
    let id: ComposerWorks.SetID
    let works: [WorkIndex.Work]
    /// The set is the last row of its section.
    let isLast: Bool
    @Bindable var openSets: OpenSets

    var body: some View {
        DisclosureGroup(isExpanded: $openSets[id]) {
            ForEach(works) { work in
                WorkRow(work: work)
                    .pageRow()
                    .itemSeparator(first: false, last: isLast && work.id == works.last?.id)
            }
        } label: {
            VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                Text(id.name)
                    .typeStyle(.body)
                    .ink()
                Text("\(works.count) works")
                    .typeStyle(.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
            .rowDimmed(model.rowDimming.dims(works))
            .accessibilityElement(children: .combine)
            .accessibilityValue(openSets[id] ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("set")
        }
    }
}
