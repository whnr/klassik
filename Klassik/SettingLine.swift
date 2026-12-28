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

extension View {
    /// The insets, the height and the touch area of one line in a card of a sheet.
    func sheetLine() -> some View {
        padding(.horizontal, Layout.editLineInset)
            .frame(minHeight: Layout.editLineHeight)
            .contentShape(.rect)
    }
}
