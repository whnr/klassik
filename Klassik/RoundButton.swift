import SwiftUI

/// A round button beside the field, as search.html .fieldrow .roundglass draws it.
struct RoundButton: View {
    let symbol: String
    let icon: CGFloat
    let label: String
    let identifier: String
    var isEnabled = true
    var isOn = false
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var size = Layout.searchButton

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .frame(width: icon * size / Layout.searchButton, height: icon * size / Layout.searchButton)
                .foregroundStyle(isEnabled ? (isOn ? Palette.tint : Palette.textPrimary) : Palette.textTertiary)
                .frame(width: size, height: size)
                .background(Palette.fillQuiet, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(FlatPress())
        // The x pill stays in place when there is nothing to clear, so the field never changes width.
        .disabled(!isEnabled)
        .accessibilityLabel(LocalizedStringKey(label))
        .accessibilityIdentifier(identifier)
    }
}
