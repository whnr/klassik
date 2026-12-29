import SwiftUI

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
