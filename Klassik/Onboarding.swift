import SwiftUI

/// The way from the first launch to the app: Welcome, Connect, Classical Filter, first composer. The model names the
/// step that a listener comes back to. The pages before it stay behind the back button. Welcome and the Classical
/// Filter open the tagging guide.
struct OnboardingView: View {
    private enum Page: Hashable {
        case connect, filter, composer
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
        let pages: [Page] =
            switch step {
            case .welcome: []
            case .filter: [.connect, .filter]
            // Before the first composer of the sample server stands Welcome.
            case .composer: login?.isSample == true ? [.composer] : [.connect, .filter, .composer]
            }
        _path = State(initialValue: pages)
    }

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeView(
                openGuide: { path = [.welcomeGuide] }, connect: { path = [.connect] },
                sampleIsRead: { Task { await openFirstComposer() } }
            )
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
                                onContinue: { Task { await proceed() } })
                        case .composer:
                            FirstComposerView()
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
        .onChange(of: path) { old, new in
            guard old.last == .composer, new.last != .composer else { return }
            if old == [.composer] { model.leaveSampleServer() } else { model.reopenFilter() }
        }
        // Continue can replace this view while the library can still sync, and a cancelled sync would show as failed.
        .task { Task { await model.start() } }
    }

    /// Continue. Without a first composer to pick, the app replaces this view and starts by itself.
    private func proceed() async {
        await model.setFilter()
        guard model.onboarding == .composer else { return }
        if path.last == .filter { path.append(.composer) }
        await model.start()
    }

    /// The sample server skips Connect and the Classical Filter.
    private func openFirstComposer() async {
        guard model.onboarding == .composer else { return }
        path = [.composer]
        await model.start()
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
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    let openGuide: () -> Void
    let connect: () -> Void
    /// The library of the sample server is read, so the first composer can open.
    let sampleIsRead: () -> Void
    @State private var isOpeningSample = false
    @State private var error: String?
    @State private var confirmsSignOut = false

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
                StepActions(
                    title: "Connect to Your Server", identifier: "welcome-connect", action: connect, other: sample
                ) { status }
                .disabled(isOpeningSample)
                .signOutConfirmation(isPresented: $confirmsSignOut, server: model.credentials?.url) { openSample() }
            }
        }
        // The page shows the name of the app. The next page names this one on its back button.
        .environment(\.pageHeading, "Klassik")
        .navigationTitle("Welcome")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Nil when the build holds no login of the sample server.
    private var sample: StepChoice? {
        guard let login = model.sampleServer else { return nil }
        return StepChoice(title: "Try the Sample Server", identifier: "welcome-sample") {
            // Back from the Classical Filter leads here with an account, and its downloads would leave the device.
            if model.isAnotherAccount(login), !model.tracks.downloads.isEmpty {
                confirmsSignOut = true
            } else {
                openSample()
            }
        }
    }

    @ViewBuilder private var status: some View {
        if isOpeningSample {
            Text(verbatim: model.library.signInProgress)
                .accessibilityAddTraits(.updatesFrequently)
        } else if let error {
            Text(verbatim: error)
                .foregroundStyle(.red)
                .accessibilityIdentifier("sample-error")
        } else if model.sampleServer != nil {
            Text("The sample server holds free recordings. Your queue, favourites and plays stay on this iPhone.")
        }
    }

    private func openSample() {
        guard !isOpeningSample else { return }
        isOpeningSample = true
        error = nil
        Task {
            error = await model.trySampleServer()
            isOpeningSample = false
            if let error {
                AccessibilityNotification.Announcement(error).post()
            } else {
                sampleIsRead()
            }
        }
    }

    /// The page takes the tap, so the URL only makes the text a link.
    private var guideLink: AttributedString {
        LinkStyle(contrast: contrast).link(AttributedString(L("How to Tag")), to: TaggingGuide.fullGuide)
    }
}

/// The composers with the most works, as a row of the Library. A face or the title of the row opens its page in the
/// app.
private struct FirstComposerView: View {
    @Environment(AppModel.self) private var model
    /// Takes the page that the row opens. The app then starts with that page on the Library stack.
    @State private var navigator = AppNavigator()

    private var intro: String {
        if model.credentials?.isSample == true {
            L("Select a composer to continue learning about the app. These have the most works on the sample server.")
        } else {
            L("Select a composer to continue learning about the app. These have the most works in your library.")
        }
    }

    var body: some View {
        PageList(ground: .backgroundGrouped) {
            Text(verbatim: intro)
                .typeStyle(Layout.onboardingIntro)
                .foregroundStyle(Palette.textPrimary)
                .keepsEveryLine()
                .pageEdges(top: Layout.onboardingIntroTop)
                .listRowSeparator(.hidden)

            if let row = LibraryPage.firstComposerRow(in: model.library.index) {
                LibrarySectionView(section: row)
                    .padding(.top, Layout.firstComposersTop)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            } else if model.library.syncedAt == nil {
                // The sample server skips the Classical Filter page, which else shows the read. A restart can come here
                // before the library is there.
                LibraryReadStatus()
                    .pageEdges(top: Layout.firstComposersTop)
                    .listRowSeparator(.hidden)
            }

            StepActions(
                title: "Or go to Library", identifier: "first-composer-library", role: .other,
                action: { model.openLibrary() }
            ) {}
            .pagePadding()
        }
        .environment(navigator)
        .onChange(of: navigator.pages(in: .library)) { _, pages in
            if let page = pages.first { model.openLibrary(at: page) }
        }
        .pageTitle(L("Start with a Composer"))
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

/// The other choice of a step that has a way forward.
struct StepChoice {
    let title: String
    let identifier: String
    let action: () -> Void
}

/// The big button of a step, the other choice under it, and a line that says what happens or what is missing. The way
/// forward takes the accent, the other choice the quiet fill.
struct StepActions<Foot: View>: View {
    enum Role { case forward, other }

    let title: String
    let identifier: String
    var role: Role = .forward
    let action: () -> Void
    var other: StepChoice?
    @ViewBuilder let foot: Foot

    var body: some View {
        VStack(spacing: Layout.stepActionsGap) {
            button(StepChoice(title: title, identifier: identifier, action: action), filled: role == .forward)
            if let other { button(other, filled: false) }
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

    private func button(_ choice: StepChoice, filled: Bool) -> some View {
        Button(action: choice.action) {
            CapsuleLabel(
                title: choice.title, systemImage: nil, filled: filled, verticalPadding: Layout.stepButtonPadding)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(choice.identifier)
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
