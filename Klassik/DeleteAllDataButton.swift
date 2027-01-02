import SwiftUI

/// The confirmation hangs on the button, so iOS points its popover at the action.
struct DeleteAllDataButton: View {
    enum Appearance { case row, step }

    var appearance: Appearance = .row
    @Environment(AppModel.self) private var model
    @State private var failure: String?
    @State private var loss = DeviceDataReset.Loss()
    @State private var confirms = false

    var body: some View {
        source
            .accessibilityIdentifier("delete-all-data")
            .confirmationDialog("Delete All Data?", isPresented: $confirms, titleVisibility: .visible) {
                Button("Delete All Data", role: .destructive) {
                    do { try model.requestDataReset() } catch { failure = error.localizedDescription }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    L("This deletes all Klassik data for every account on this iPhone, including:")
                        + "\n" + L("\(loss.notes) notes")
                        + "\n" + L("\(loss.plays) unsent plays")
                        + (loss.incomplete ? "\n" + L("Some notes or plays could not be counted.") : "")
                        + "\n\n" + L("Your server and exported files stay unchanged.")
                        + " " + L("Your library and the favourites on your server come back when you sign in again.")
                )
            }
            // The reset marker can fail before the deletion starts.
            .alert(
                "Could Not Delete All Data",
                isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
            ) {
                Button("OK") { failure = nil }
            } message: {
                Text(failure ?? "")
            }
    }

    @ViewBuilder private var source: some View {
        switch appearance {
        case .row:
            Button("Delete All Data", role: .destructive, action: confirm)
        case .step:
            Button(role: .destructive, action: confirm) {
                CapsuleLabel(
                    title: "Delete All Data", systemImage: nil, filled: false,
                    verticalPadding: Layout.stepButtonPadding, role: .destructive)
            }
            .buttonStyle(.plain)
        }
    }

    private func confirm() {
        loss = DeviceDataReset().loss()
        confirms = true
    }
}
