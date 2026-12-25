import SwiftUI

/// What the listener typed on Connect.
struct LoginEntry {
    var address: String
    var username: String
    var password: String

    /// `login` fills the fields for a listener who comes back from the next step.
    init(login: ServerCredentials?) {
        // The screens workflow fills in the fixture server through the environment.
        let environment = ProcessInfo.processInfo.environment
        address = login?.url.absoluteString ?? environment["KLASSIK_SERVER_URL"] ?? ""
        username = login?.username ?? environment["KLASSIK_USERNAME"] ?? ""
        password = login?.password ?? environment["KLASSIK_PASSWORD"] ?? ""
    }

    var credentials: ServerCredentials? {
        guard let url = ServerCredentials.normalizedURL(from: address), !username.isEmpty, !password.isEmpty else {
            return nil
        }
        return ServerCredentials(url: url, username: username, password: password)
    }
}

/// The account of the listener. Sign In checks it and reads the library, and one line under the button counts the
/// tracks. A failed sign-in keeps the entries and says why.
struct ConnectView: View {
    private enum Field: Hashable {
        case address, username, password
    }

    @Environment(AppModel.self) private var model
    @Binding var entry: LoginEntry
    /// The library is read, so the Classical Filter page can open.
    let onRead: () -> Void
    @State private var error: String?
    @State private var isSigningIn = false
    @State private var confirmsSignOut = false
    @FocusState private var focus: Field?

    var body: some View {
        PageForm {
            Section {
                Group {
                    LabeledContent("Server Address") {
                        TextField("Server Address", text: $entry.address, prompt: Text("music.example.org"))
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .focused($focus, equals: .address)
                            .submitLabel(.next)
                            .onSubmit { focus = .username }
                            .accessibilityIdentifier("server-url")
                    }
                    LabeledContent("Username") {
                        TextField("Username", text: $entry.username, prompt: Text("Required"))
                            .multilineTextAlignment(.trailing)
                            .textContentType(.username)
                            .focused($focus, equals: .username)
                            .submitLabel(.next)
                            .onSubmit { focus = .password }
                            .accessibilityIdentifier("username")
                    }
                    LabeledContent("Password") {
                        SecureField("Password", text: $entry.password, prompt: Text("Required"))
                            .multilineTextAlignment(.trailing)
                            .textContentType(.password)
                            .focused($focus, equals: .password)
                            .submitLabel(.go)
                            .onSubmit { signIn() }
                            .accessibilityIdentifier("password")
                    }
                }
                .foregroundStyle(Palette.textPrimary)
            } header: {
                Text("Account")
            } footer: {
                Text("Enter the address of your OpenSubsonic server and your account.")
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            StepSection {
                StepActions(title: "Sign In", identifier: "connect", action: { signIn() }) { status }
                    .disabled(entry.credentials == nil || isSigningIn)
                    .signOutConfirmation(isPresented: $confirmsSignOut, server: model.credentials?.url) {
                        if let candidate = entry.credentials { submit(candidate) }
                    }
            }
        }
        .pageTitle(L("Connect to Your Server"))
    }

    @ViewBuilder private var status: some View {
        if isSigningIn {
            Text(verbatim: progress)
                .accessibilityAddTraits(.updatesFrequently)
        } else if let error {
            Text(verbatim: error)
                .foregroundStyle(.red)
                .accessibilityIdentifier("connect-error")
        }
    }

    private var progress: String {
        let library = model.library
        return library.isSyncing ? L("Syncing… \(library.received) tracks") : L("Signing in…")
    }

    private func signIn() {
        guard let candidate = entry.credentials, !isSigningIn else { return }
        focus = nil
        if model.isAnotherAccount(candidate), !model.tracks.downloads.isEmpty {
            confirmsSignOut = true
        } else {
            submit(candidate)
        }
    }

    private func submit(_ candidate: ServerCredentials) {
        isSigningIn = true
        error = nil
        Task {
            error = await model.signIn(candidate)
            isSigningIn = false
            if let error {
                AccessibilityNotification.Announcement(error).post()
            } else {
                onRead()
            }
        }
    }
}
