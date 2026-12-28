import SwiftUI

/// The check mark before a choice or a link. It keeps its place when the line is not checked.
/// The glyph has a fixed size. If it grew with the text, it would leave its column and touch the name.
struct CheckMark: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: "checkmark")
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .foregroundStyle(Palette.tint)
            .frame(width: Layout.editCheckGlyph)
            .frame(width: Layout.editCheckWidth)
            .opacity(isOn ? 1 : 0)
            .accessibilityHidden(true)
    }
}
