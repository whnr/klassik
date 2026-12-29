import SwiftUI

/// The read of a library without a track so far: its count, why it failed, or that the server has no music, with a way
/// to try again.
struct LibraryReadStatus: View {
    @Environment(AppModel.self) private var model

    private var text: String {
        let library = model.library
        if library.isSyncing { return L("Syncing… \(library.received) tracks") }
        if model.isStarting { return L("Syncing…") }
        if let error = library.syncError { return L("Sync failed: \(error)") }
        if library.hasNoMusic { return L("The server has no music. Scan your files on the server, then try again.") }
        return L("Not synced.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.rowLineGap) {
            Text(verbatim: text)
                .typeStyle(Layout.classicalFilterServer)
                .foregroundStyle(Palette.textSecondary)
                .keepsEveryLine()
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("library-read-status")
            if !model.library.isSyncing, !model.isStarting, model.canRetryLibraryRead {
                Button("Try Again") { Task { await model.readLibrary() } }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("library-read-again")
            }
        }
    }
}
