import SwiftUI

/// The line in place of results when nothing matches.
struct SearchNoMatch: View {
    var body: some View {
        Text("No work, name or album matches.")
            .typeStyle(.subheadline)
            .foregroundStyle(Palette.textSecondary)
            .listRowSeparator(.hidden)
            .pageEdges(top: Layout.searchNoMatchTop)
            .accessibilityIdentifier("search-no-match")
    }
}
