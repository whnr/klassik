import SwiftUI

/// The scope strip and the find field above a term list. The filter sheet and the Classical Filter page share it.
struct TermPickerHead<Scope: Hashable>: View {
    let scopes: [Scope]
    let title: (Scope) -> String
    /// The prompt of the field that narrows the terms of the scope.
    let prompt: String
    @Binding var scope: Scope
    @Binding var narrowing: String
    var style = PageTabsStyle.kinds
    var trailing: AnyView? = nil

    var body: some View {
        VStack(spacing: 0) {
            PageTabs(tabs: scopes, title: title, selection: $scope, style: style, trailing: trailing)
                .accessibilityIdentifier("filter-scopes")
                .padding(.bottom, Layout.filterKindsBottom)
            NarrowField(text: $narrowing, prompt: prompt)
        }
        .onChange(of: scope) { narrowing = "" }
    }
}

/// A term with a check when it is in use. `count` gives the result rows or albums that remain after a tap.
struct TermRow: View {
    let name: String
    let count: Int
    let isUsed: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Layout.trailGap) {
                Text(name)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isUsed {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Palette.tint)
                        .accessibilityHidden(true)
                }
                Text(count.localized())
                    .typeStyle(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textSecondary)
            }
            .frame(minHeight: Measure.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(FlatPress())
        .accessibilityAddTraits(isUsed ? .isSelected : [])
        .accessibilityIdentifier("filter-term")
    }
}

/// The field that narrows the terms of one scope.
private struct NarrowField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var isFocused: Bool
    @ScaledMetric(relativeTo: .body) private var height = Layout.narrowHeight
    @ScaledMetric(relativeTo: .body) private var icon = Layout.narrowIcon

    var body: some View {
        HStack(spacing: Layout.narrowGap) {
            Image(systemName: "magnifyingglass")
                .resizable()
                .scaledToFit()
                .frame(width: icon, height: icon)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Palette.textSecondary))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit { isFocused = false }
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("filter-narrow")
        }
        .padding(.horizontal, Layout.narrowInset)
        .frame(minHeight: height)
        .background(Palette.fillQuiet, in: RoundedRectangle(cornerRadius: Layout.narrowCorner))
    }
}
