import SwiftUI

/// Filters opens and closes the filter sheet, with a badge that counts the conditions while the sheet is closed.
struct FiltersButton: View {
    let conditions: Int
    @Binding var isOpen: Bool
    var focused: FocusState<Bool>.Binding
    @ScaledMetric(relativeTo: .caption) private var badge = Layout.badgeSize

    private var shown: Int { isOpen ? 0 : conditions }

    var body: some View {
        RoundButton(
            symbol: "line.3.horizontal.decrease", icon: Layout.searchButtonIcon, label: "Filters",
            identifier: "search-filters", isOn: isOpen
        ) {
            // The keyboard goes down as the sheet rises; the sheet never rides on the search keyboard.
            focused.wrappedValue = false
            isOpen.toggle()
        }
        .overlay(alignment: .topTrailing) {
            if shown > 0 {
                Text(shown.localized())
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
        .accessibilityValue(shown > 0 ? WorkIndex.Recording.count(shown, .condition) : "")
    }
}
