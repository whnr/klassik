import SwiftUI

/// A capsule button face: filled in the accent, or muted on the quiet fill.
struct CapsuleLabel: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let systemImage: String?
    let filled: Bool
    var verticalPadding: CGFloat = 0
    var role: ButtonRole? = nil

    private var ink: AnyShapeStyle {
        if !isEnabled { return AnyShapeStyle(Palette.textTertiary) }
        if role == .destructive { return AnyShapeStyle(Color(uiColor: .systemRed)) }
        return AnyShapeStyle(filled ? Palette.onAccent : Palette.tint)
    }

    var body: some View {
        HStack(spacing: Layout.capsuleGap) {
            if let systemImage {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
            }
            Text(LocalizedStringKey(title))
                .fixedSize(horizontal: false, vertical: true)
        }
        .typeStyle(Layout.capsuleLabel)
        .multilineTextAlignment(.center)
        .foregroundStyle(ink)
        .padding(.horizontal, Layout.capsuleInset)
        .padding(.vertical, verticalPadding)
        .frame(maxWidth: .infinity, minHeight: Layout.capsuleHeight)
        .background(filled && isEnabled ? Palette.accentFill : Palette.fillQuiet, in: .capsule)
        .contentShape(.capsule)
    }
}
