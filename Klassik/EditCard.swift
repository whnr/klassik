import SwiftUI

/// A grouped list of the sheet: lines on the row ground with rounded corners.
struct EditCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.backgroundRow, in: RoundedRectangle(cornerRadius: Radius.m))
            .clipShape(RoundedRectangle(cornerRadius: Radius.m))
            .padding(.top, Layout.editSectionTop)
    }
}
