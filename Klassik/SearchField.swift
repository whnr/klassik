import SwiftUI

/// The search field row: a magnifier, the text and a clear button that clears the text only.
/// Search pages need a field under the title. The Search tab moves `searchable` to the bottom.
struct SearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var submit: () -> Void = {}
    var prompt: LocalizedStringKey = "Work or name"
    var identifier = "search-field"
    @ScaledMetric(relativeTo: .body) private var height = Layout.searchFieldHeight
    @ScaledMetric(relativeTo: .body) private var icon = Layout.searchFieldIcon

    var body: some View {
        HStack(spacing: Layout.searchFieldGap) {
            Image(systemName: "magnifyingglass")
                .resizable()
                .scaledToFit()
                .frame(width: icon, height: icon)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Palette.textSecondary))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .focused(focused)
                .submitLabel(.search)
                .onSubmit {
                    focused.wrappedValue = false
                    submit()
                }
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier(identifier)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Palette.textSecondary)
                }
                .buttonStyle(FlatPress())
                .accessibilityLabel("Clear")
                .accessibilityIdentifier("search-clear")
            }
        }
        .padding(.leading, Layout.searchFieldLeading)
        .padding(.trailing, Layout.searchFieldTrailing)
        .frame(minHeight: height)
        .background(Palette.fillQuiet, in: RoundedRectangle(cornerRadius: Layout.searchFieldCorner))
    }
}
