import SwiftUI

/// The quiet line of an offline state. Library and Search share one cause and one persisted choice (ADR 0061). A
/// sheet gives its own hint, which has no choice.
struct OfflineLine: View {
    @Environment(AppModel.self) private var model
    @ScaledMetric(relativeTo: .footnote) private var iconSize = Layout.offlineIconEm * TypeStyle.footnote.size
    /// The text of a sheet. Nil: the cause and the choice of the app.
    private let hint: String?

    init(hint: String? = nil) { self.hint = hint }

    var body: some View {
        let offline = model.displayedOffline
        if let hint {
            line(Text(verbatim: hint))
                .accessibilityIdentifier("offline-hint")
        } else if offline.isOffline {
            line(OfflineChoiceText(offline: offline))
                .listRowSeparator(.hidden)
                .pageEdges(bottom: Layout.offlineBottom)
                .accessibilityIdentifier("offline-line")
        }
    }

    private func line<Words: View>(_ text: Words) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Layout.offlineGap) {
            Image(systemName: "wifi.slash")
                .frame(width: iconSize)
                .accessibilityHidden(true)
            text
        }
        .typeStyle(Layout.offlineLine)
        .foregroundStyle(Palette.textSecondary)
        .keepsEveryLine()
    }
}

struct OfflineChoiceText: View {
    let offline: OfflineState
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Text(
            AttributedString((offline.line ?? "") + " ")
                + LinkStyle(contrast: contrast).link(AttributedString(offline.action), to: Self.choice)
        )
        .environment(
            \.openURL,
            OpenURLAction { _ in
                model.staysOffline.toggle()
                return .handled
            }
        )
    }

    private static let choice = URL(string: "klassik://offline-choice")!
}
