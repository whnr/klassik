import SwiftUI

/// The way from the first launch to the app: Welcome, Connect, then the Classical Filter. The model names the step
/// that a listener comes back to. The pages before it stay behind the back button. Welcome and the Classical Filter
/// open the tagging guide.
struct OnboardingView: View {
    private enum Page: Hashable {
        case connect, filter
        /// Welcome stands before sign-in, so its guide has no counts.
        case welcomeGuide
        case filterGuide
        case albumsToTag(GuideTag)
    }

    @Environment(AppModel.self) private var model
    @State private var path: [Page]
    /// The entries of Connect. They stay when the listener goes back to Welcome.
    @State private var entry: LoginEntry

    init(step: OnboardingStep, login: ServerCredentials?) {
        _entry = State(initialValue: LoginEntry(login: login))
        _path = State(initialValue: step == .filter ? [.connect, .filter] : [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeView(openGuide: { path = [.welcomeGuide] }, connect: { path = [.connect] })
                .onboardingPage()
                .navigationDestination(for: Page.self) { page in
                    Group {
                        switch page {
                        case .connect:
                            ConnectView(entry: $entry) {
                                // The listener can go back while the library loads.
                                if path == [.connect] { path.append(.filter) }
                            }
                        case .filter:
                            ClassicalFilterView(
                                openGuide: { path.append(.filterGuide) },
                                onContinue: { Task { await model.setFilter() } })
                        case .welcomeGuide:
                            TaggingGuideView(library: nil, albumsToTag: Page.albumsToTag)
                        case .filterGuide:
                            TaggingGuideView(library: model.library, albumsToTag: Page.albumsToTag)
                        case .albumsToTag(let tag):
                            AlbumsToTagView(tag: tag, index: nil)
                        }
                    }
                    .onboardingPage()
                }
        }
        // Continue replaces this view while the library can still sync, and a cancelled sync would show as failed.
        .task { Task { await model.start() } }
    }
}

extension View {
    /// As on every page, the form draws the heading and the bar shows no title.
    fileprivate func onboardingPage() -> some View {
        toolbar(removing: .title)
    }
}

/// What Klassik does, the three tags that it needs, and the way to Connect.
private struct WelcomeView: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let openGuide: () -> Void
    let connect: () -> Void

    var body: some View {
        PageForm {
            Text("Klassik plays the classical music on your own server, by composer and by work.")
                .typeStyle(Layout.onboardingIntro)
                .foregroundStyle(Palette.textPrimary)
                .keepsEveryLine()
                .listRowInsets(.top, Layout.onboardingIntroTop)
                .listRowInsets(.bottom, 0)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            Section {
                // An example of each tag, as a file holds it.
                TagExample(title: "Composer", value: "Ludwig van Beethoven")
                TagExample(title: "Work", value: "Symphony No. 5")
                TagExample(title: "Genre", value: "Classical")
            } header: {
                Text("Your files need three tags")
            } footer: {
                Text(AttributedString(L("Klassik finds works through these tags.") + " ") + guideLink)
                    .environment(
                        \.openURL,
                        OpenURLAction { _ in
                            openGuide()
                            return .handled
                        }
                    )
                    .accessibilityIdentifier("welcome-guide")
            }

            StepSection {
                StepActions(title: "Connect to Your Server", identifier: "welcome-connect", action: connect) {}
            }
        }
        // The page shows the name of the app. The next page names this one on its back button.
        .environment(\.pageHeading, "Klassik")
        .navigationTitle("Welcome")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The page takes the tap, so the URL only makes the text a link.
    private var guideLink: AttributedString {
        LinkStyle(contrast: contrast).link(AttributedString(L("How to Tag")), to: TaggingGuide.fullGuide)
    }
}

/// The section of a step whose way forward ends the page.
struct StepSection<Row: View>: View {
    @ViewBuilder let row: Row

    var body: some View {
        Section {
            row.padding(.bottom, Layout.stepActionsBottom)
        }
        .listSectionSpacing(0)
    }
}

/// The way forward of a step: one big accent button, and a line under it that says what happens or what is missing.
struct StepActions<Foot: View>: View {
    let title: String
    let identifier: String
    let action: () -> Void
    @ViewBuilder let foot: Foot

    var body: some View {
        VStack(spacing: Layout.stepActionsGap) {
            Button(action: action) {
                CapsuleLabel(
                    title: title, systemImage: nil, filled: true, verticalPadding: Layout.stepButtonPadding)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
            foot
                .typeStyle(Layout.footnote)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .keepsEveryLine()
                .padding(.horizontal, Layout.stepFootInset)
        }
        .frame(maxWidth: .infinity)
        .listRowInsets(EdgeInsets(top: Layout.stepActionsTop, leading: 0, bottom: 0, trailing: 0))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

/// Continue on the Classical Filter page. It is off while no album passes, and the line under it says why.
struct FilterContinue: View {
    let library: Library
    let action: () -> Void

    private var isOff: Bool { library.totals.albums == 0 }

    private var reason: String? {
        // Before the first sync no album is known, and a server can have no music. The page then says so at its top.
        guard isOff, library.syncedAt != nil, !library.hasNoMusic else { return nil }
        return library.filter.conditions.isEmpty
            ? L("The filter has no condition, so no album passes. Add a condition to continue.")
            : L("No album passes the filter. Remove a condition to continue.")
    }

    var body: some View {
        StepActions(title: "Continue", identifier: "filter-continue", action: action) {
            if let reason {
                Text(verbatim: reason)
                    .accessibilityIdentifier("filter-continue-off")
            } else {
                // The specimen keeps the gap above the line without a reason too.
                Color.clear.frame(height: 0)
            }
        }
        .disabled(isOff)
        .onChange(of: reason) {
            if let reason { AccessibilityNotification.Announcement(reason).post() }
        }
    }
}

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
            if !model.library.isSyncing, !model.isStarting {
                Button("Try Again") { Task { await model.readLibrary() } }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("library-read-again")
            }
        }
    }
}
