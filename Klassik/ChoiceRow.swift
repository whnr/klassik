import SwiftUI

/// One choice of a sheet, with a check when it is the chosen one.
struct ChoiceRow<Label: View>: View {
    let isChosen: Bool
    let choose: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Layout.editLineGap) {
                CheckMark(isOn: isChosen)
                label
                    .foregroundStyle(Palette.textPrimary)
                Spacer(minLength: 0)
            }
            .typeStyle(.body)
            .sheetLine()
        }
        .buttonStyle(FlatPress())
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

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
