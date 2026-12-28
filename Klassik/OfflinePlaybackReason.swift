import SwiftUI

/// The disabled Play control names its cause, as work.html and player.html require.
struct OfflinePlaybackReason: View {
    var style = Layout.offlineReason

    var body: some View {
        Text("Not on this iPhone")
            .typeStyle(style)
            .foregroundStyle(Palette.textSecondary)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("offline-why")
    }
}
