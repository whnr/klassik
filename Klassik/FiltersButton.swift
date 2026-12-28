import SwiftUI

/// Filters, with a badge that counts the conditions while the sheet is closed.
struct FiltersButton: View {
    let conditions: Int
    let isOpen: Bool
    let action: () -> Void
    @ScaledMetric(relativeTo: .caption) private var badge = Layout.badgeSize

    var body: some View {
        RoundButton(
            symbol: "line.3.horizontal.decrease", icon: Layout.searchButtonIcon, label: "Filters",
            identifier: "search-filters", isOn: isOpen, action: action
        )
        .overlay(alignment: .topTrailing) {
            if conditions > 0 {
                Text(conditions.localized())
                    .typeStyle(.caption1)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, Layout.badgePadding)
                    .frame(minWidth: badge, minHeight: badge)
                    .background(Palette.accentFill, in: Capsule())
                    .offset(x: -Layout.badgeOffset, y: Layout.badgeOffset)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityValue(conditions > 0 ? WorkIndex.Recording.count(conditions, .condition) : "")
    }
}
