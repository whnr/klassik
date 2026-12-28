import SwiftUI

/// Counts and carets must stay at the trailing edge when a title wraps.
struct DisclosureRow<Label: View>: View {
    @ViewBuilder let label: Label

    var body: some View {
        HStack(spacing: Layout.rowGap) {
            label
                .labeledContentStyle(TrailingValue())
                .frame(maxWidth: .infinity, alignment: .leading)
            DisclosureArrow()
                .accessibilityHidden(true)
        }
    }
}

/// The one arrow of everything that opens, `ICON.chevron` of the specimen. A row that places its arrow itself, or
/// turns it, draws this one.
struct DisclosureArrow: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .typeStyle(.footnote)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.textTertiary)
    }
}
