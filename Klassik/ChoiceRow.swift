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
