import SwiftUI

/// A setting of a sheet with its value. A tap opens its choices.
struct SettingLine: View {
    let title: String
    let value: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            DisclosureRow { SettingText(title: title, value: value) }
                .sheetLine()
        }
        .buttonStyle(FlatPress())
    }
}

/// The title and the value of a setting. It stands alone where the setting has one choice only.
struct SettingText: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: Layout.editLineGap) {
            Text(verbatim: title)
                .foregroundStyle(Palette.textPrimary)
            Spacer(minLength: 0)
            Text(verbatim: value)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.trailing)
        }
        .typeStyle(.body)
    }
}

extension View {
    /// The insets, the height and the touch area of one line in a card of a sheet.
    func sheetLine() -> some View {
        padding(.horizontal, Layout.editLineInset)
            .frame(minHeight: Layout.editLineHeight)
            .contentShape(.rect)
    }
}
