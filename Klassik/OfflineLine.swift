import SwiftUI

/// Library and Search share one cause and one persisted choice (ADR 0061).
struct OfflineLine: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .footnote) private var iconSize = Layout.offlineIconEm * TypeStyle.footnote.size

    var body: some View {
        let offline = model.offline
        if let cause = offline.line {
            HStack(alignment: .firstTextBaseline, spacing: Layout.offlineGap) {
                Image(systemName: "wifi.slash")
                    .frame(width: iconSize)
                    .accessibilityHidden(true)
                Text(
                    AttributedString(cause + " ")
                        + LinkStyle(contrast: contrast).link(AttributedString(offline.action), to: Self.choice)
                )
                .environment(
                    \.openURL,
                    OpenURLAction { _ in
                        model.staysOffline.toggle()
                        return .handled
                    })
            }
            .typeStyle(Layout.offlineLine)
            .foregroundStyle(Palette.textSecondary)
            .keepsEveryLine()
            .listRowSeparator(.hidden)
            .pageEdges(bottom: Layout.offlineBottom)
            .accessibilityIdentifier("offline-line")
        }
    }

    private static let choice = URL(string: "klassik://offline-choice")!
}
