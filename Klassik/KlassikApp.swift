import SwiftUI

/// The system starts Klassik again for a finished background transfer. It then needs the session at launch, and
/// the handler it passes is called when the session has delivered its events.
final class KlassikAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        _ = BackgroundDownloads.shared
        return true
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        BackgroundDownloads.shared.attach(completion: completionHandler)
    }
}

@main
struct KlassikApp: App {
    @UIApplicationDelegateAdaptor(KlassikAppDelegate.self) private var delegate
    @State private var session: DeviceResetSession

    init() {
        // Recovery reports a marker read error. The walk must leave the settings alone until then.
        if (try? DeviceDataReset().isPending()) == false { Self.resetSettingsForTheWalk() }
        let session = DeviceResetSession()
        _session = State(initialValue: session)
        PersonSweepBackground.register(session)
        BundledFonts.register()
        // UIKit draws the large title of a navigation bar, and SwiftUI has no modifier for its font.
        let title = TypeStyle.pageTitle
        let family = session.model == nil ? AccentFamily.standard : .current
        if let face = title.face, let font = UIFont(name: face, size: title.size) {
            UINavigationBar.appearance().largeTitleTextAttributes = [
                .font: UIFontMetrics(forTextStyle: .title1).scaledFont(for: font),
                .foregroundColor: UIColor(named: Palette.textPrimary.assetName(in: family)) ?? UIColor.label,
            ]
        }
    }

    /// A test run reuses the simulator, and these switches survive a relaunch. Each run starts with their defaults.
    /// It runs before the first colour, because the first colour reads the accent.
    private static func resetSettingsForTheWalk() {
        guard LaunchArgument.resetServer.isSet() else { return }
        for setting in [Setting.showsTaps, .accent, .textFallback] {
            UserDefaults.standard.removeObject(forKey: setting.rawValue)
        }
    }

    /// The UI walk takes the dark room with `-darkRoom`: the simulator appearance does not reach a launched app
    /// on the runner. Release builds follow the system.
    private static var launchScheme: ColorScheme? {
        #if DEBUG
            if LaunchArgument.darkRoom.isSet() { return .dark }
        #endif
        return nil
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if BarProbe.current == .control {
                    BarProbeControl()
                } else if let model = session.model {
                    RootView()
                        .environment(model)
                        .id(ObjectIdentifier(model))
                } else {
                    ResetRecoveryView(session: session)
                }
            }
            .preferredColorScheme(Self.launchScheme)
        }
    }
}

private struct ResetRecoveryView: View {
    let session: DeviceResetSession

    var body: some View {
        if let failure = session.failure {
            ContentUnavailableView {
                Label(failure.title, systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure.message)
            } actions: {
                Button("Try Again") { Task { await session.recover() } }
            }
        } else {
            ProgressView("Deleting all data…")
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Setting.showsTaps.rawValue) private var showTaps = false
    #if DEBUG
        @State private var walkSignInError: String?
    #endif

    var body: some View {
        Group {
            if model.needsOnboardingDecision {
                Color.clear
                    .task { await model.readKeptLibrary() }
            } else if let step = model.onboarding {
                OnboardingView(step: step, login: model.credentials)
            } else {
                TabsView(opening: model.firstPage)
                    .task { await model.start() }
                    // Connect on the Library can change the account. The new one starts with its own pages.
                    .id(model.credentials.map(CoverArt.account))
            }
        }
        #if DEBUG
            .task { await signInForWalk() }
            .overlay {
                if let walkSignInError {
                    Text(verbatim: walkSignInError).accessibilityIdentifier("walk-sign-in-error")
                }
            }
        #endif
        .onChange(of: scenePhase, initial: true) { previous, phase in
            if phase == .active {
                model.connection.enterForeground()
                model.lookups.enterForeground()
                guard previous != phase else { return }
                Task { await model.playback.synchronizeListeningData() }
                Task { await model.recordingOrder.refresh() }
                Task { await model.checkForChanges() }
            }
            if phase == .background {
                model.connection.enterBackground()
                model.lookups.enterBackground()
                guard previous != phase else { return }
                Task { await model.playback.saveQueue() }
                if model.credentials != nil { PersonSweepBackground.schedule() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { PersonSweepBackground.resume(model) }
        }
        .alert(
            "Favourites",
            isPresented: Binding(
                get: { model.recordingOrder.error != nil },
                set: { if !$0 { model.recordingOrder.error = nil } }
            )
        ) {
            Button("OK") { model.recordingOrder.error = nil }
        } message: {
            Text(model.recordingOrder.error ?? "")
        }
        // The first tip waits for Continue, the end of Onboarding.
        .onChange(of: model.onboarding != nil, initial: true) { _, isOnboarding in
            model.tips.isOnboarding = isOnboarding
        }
        .onChange(of: showTaps, initial: true) { TapIndicator.shared.setEnabled(showTaps) }
        .onChange(of: Localization.shared.textLanguages) { model.textLanguagesChanged() }
        .tint(Palette.tint)
        // The tint reads the family from the environment, so the family is set outside it.
        .environment(\.accentFamily, AccentChoice.shared.family)
    }

    #if DEBUG
        /// The walk can skip the taps, but needs the same account, first sync and filter as a listener.
        private func signInForWalk() async {
            guard LaunchArgument.walkSignIn.isSet(), LaunchArgument.resetServer.isSet(),
                model.onboarding == .welcome, !model.didStartWalkSignIn
            else { return }
            // The model lives for the launch, including a return to Welcome after Sign Out.
            model.didStartWalkSignIn = true
            guard let login = LoginEntry(login: nil).credentials else {
                walkSignInError = "Missing fixture login"
                return
            }
            // The reset deletes the cache in the background. Sign In must read a fresh library.
            await model.library.cacheWrite?.value
            guard model.library.syncError == nil else {
                walkSignInError = "Library cache reset failed"
                return
            }
            for attempt in 1...3 {
                if await model.signIn(login) != nil {
                    let failure = model.signInFailure
                    if model.signInTimedOut, attempt < 3 { continue }
                    // Error descriptions can contain the request URL or server-supplied login data.
                    if model.signInTimedOut {
                        walkSignInError = "Sign-in failed: The request timed out."
                    } else if case .server(let code, _)? = failure as? SubsonicError {
                        walkSignInError = "Sign-in failed: Subsonic error \(code)"
                    } else if case .http(let status)? = failure as? SubsonicError {
                        walkSignInError = "Sign-in failed: HTTP \(status)"
                    } else if let failure {
                        let error = failure as NSError
                        walkSignInError = "Sign-in failed: \(error.domain) (\(error.code))"
                    } else {
                        walkSignInError = "Sign-in failed"
                    }
                    return
                }
                guard model.library.syncedAt != nil, model.library.syncError == nil else {
                    walkSignInError = "First library sync failed"
                    return
                }
                await model.setFilter()
                model.openLibrary()
                return
            }
        }
    #endif
}
