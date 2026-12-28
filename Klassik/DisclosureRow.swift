import SwiftUI

/// Counts and carets must stay at the trailing edge when a title wraps.
struct DisclosureRow<Label: View>: View {
    @ViewBuilder let label: Label

    var body: some View {
        HStack(spacing: Layout.rowGap) {
            label
                .labeledContentStyle(TrailingValue())
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .typeStyle(.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textTertiary)
                .accessibilityHidden(true)
        }
    }
}
