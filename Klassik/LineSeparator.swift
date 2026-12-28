import SwiftUI

/// A hairline between two lines of a card, from the title.
struct LineSeparator: View {
    var body: some View {
        Divider().padding(.leading, Layout.editLineSeparatorInset)
    }
}
