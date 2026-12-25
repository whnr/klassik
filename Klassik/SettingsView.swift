import KlassikEngine
import SwiftUI

/// Settings, in groups, in the order Flo set: Playback, Library, Colour, Advanced settings, About.
struct SettingsView: View {
    /// Klassik is open source. The link opens in the browser.
    static let sourceCode = URL(string: "https://github.com/whnr/klassik")!

    /// Version and build, as the bundle reports them. A missing or empty value shows as "?", never as blank.
    nonisolated static func version(from info: [String: Any]?) -> String {
        func value(_ key: String) -> String {
            let text = (info?[key] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            return text.isEmpty ? "?" : text
        }
        return "\(value("CFBundleShortVersionString")) (\(value("CFBundleVersion")))"
    }

    static var version: String { version(from: Bundle.main.infoDictionary) }

    @Environment(AppModel.self) private var model
    @AppStorage(TimelineSide.storageKey) private var timelineSide = TimelineSide.standard
    @AppStorage(ComposerWorks.separatesPartialKey) private var separatesPartial = true
    @AppStorage(CoverWash.strengthKey) private var tintStrength = CoverWash.defaultStrength
    @State private var deleteError: String?

    private var tintLabel: String { "\(tintStrength.localized())×" }

    var body: some View {
        @Bindable var player = model.playback
        // A menu picker keeps the tint that it got when it was made. A new identity for each family remakes it.
        let family = AccentChoice.shared.family
        GroupedPageList {
            Section {
                Picker("Timeline", selection: $timelineSide) {
                    ForEach(TimelineSide.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("timeline-side")
                .id(family)
            } header: {
                SectionHeading("Playback")
            } footer: {
                Text("While music plays, the timeline runs on this screen edge.")
            }

            Section {
                Picker("ReplayGain", selection: $player.leveling) {
                    ForEach(VolumeLeveling.allCases) { Text($0.label).tag($0) }
                }
                .accessibilityIdentifier("replaygain")
                .id(family)
            } footer: {
                Text(
                    "Album sets one volume for a whole album, Work for each recording, Track for each track. Album and Work keep the loudness steps between movements. Off leaves the volume unchanged."
                )
            }

            Section {
                Toggle("Show Audio Quality", isOn: $player.showsAudioQuality)
                    .accessibilityIdentifier("audio-quality-setting")
            } footer: {
                Text(
                    "A line under the playback bar shows the file format and the rates, and whether the file is lossy or the sound is changed."
                )
            }

            Section {
                Toggle("Scrobbles", isOn: $player.scrobblesEnabled)
                    .accessibilityIdentifier("scrobbles")
            } footer: {
                Text("Your server counts what you play and can send it to linked listening services.")
            }

            Section {
                Toggle("Close MP3 Gaps", isOn: $player.closesMP3Gaps)
                    .accessibilityIdentifier("close-mp3-gaps")
            } footer: {
                Text(
                    "Some MP3 files leave a short silence between movements or album tracks. Klassik removes it, never music."
                )
            }

            Section {
                NavigationLink(value: Page.classicalRules) {
                    InkLabel("Classical Rules", systemImage: "line.3.horizontal.decrease.circle")
                }
                .accessibilityIdentifier("classical-rules")
                Picker("Movement Numbers", selection: $player.movementNumbering) {
                    ForEach(MovementNumbering.allCases) { Text($0.label).tag($0) }
                }
                .accessibilityIdentifier("movement-numbers")
                .id(family)
            } header: {
                SectionHeading("Library")
            } footer: {
                Text(
                    "Automatic writes I, II, III for up to 10 movements and 1, 2, 3 for more. Works whose movement names have their own numbers stay as tagged."
                )
            }

            Section {
                Toggle("Separate Partial Works", isOn: $separatesPartial)
                    .accessibilityIdentifier("partial-works")
            } footer: {
                Text("Works and recordings with missing movements get a list of their own.")
            }

            Section {
                NavigationLink(value: Page.swipeActions) {
                    InkLabel("Swipe Actions", systemImage: "arrow.left.arrow.right")
                }
                .accessibilityIdentifier("swipe-actions")
                NavigationLink(value: Page.localStorage) {
                    InkLabel("Local Storage", systemImage: "internaldrive")
                }
                .accessibilityIdentifier("local-storage")
                BackupRows()
                DeleteListeningDataButton(failure: $deleteError)
            } footer: {
                Text(
                    "Favourite works, listening notes, recent searches and waiting changes stay on this iPhone, even after you sign out."
                )
            }

            Section {
                Picker("Accent", selection: accent) {
                    ForEach(AccentFamily.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("accent")
                .id(family)
            } header: {
                SectionHeading("Colour")
            }

            Section {
                VStack {
                    LabeledContent("Player Tint") {
                        Text(tintLabel)
                    }
                    .accessibilityHidden(true)
                    Slider(
                        value: $tintStrength, in: CoverWash.strengthRange, step: CoverWash.strengthStep
                    ) {
                        Text("Player Tint")
                    }
                    // VoiceOver reads the strength, not the slider percentage.
                    .accessibilityValue(tintLabel)
                    .accessibilityIdentifier("player-tint-strength")
                }
            } footer: {
                Text("How strongly the cover colours the player.")
            }

            Section {
                NavigationLink(value: Page.dataEnrichment) {
                    LabeledContent {
                        Text(lookupState)
                            .foregroundStyle(Palette.textSecondary)
                    } label: {
                        InkLabel("Data Enrichment", systemImage: "books.vertical")
                    }
                }
                .accessibilityIdentifier("data-enrichment")
                NavigationLink(value: Page.serverConnection) {
                    LabeledContent {
                        Text(model.connectionState)
                            .foregroundStyle(Palette.textSecondary)
                    } label: {
                        InkLabel("Server Connection", systemImage: "server.rack")
                    }
                }
                .accessibilityIdentifier("server-connection")
            } header: {
                SectionHeading("Advanced settings")
            }

            Section {
                NavigationLink(value: Page.diagnostics) {
                    LabeledContent {
                        Text(waitingChanges)
                            .foregroundStyle(Palette.textSecondary)
                    } label: {
                        InkLabel("Diagnostics", systemImage: "stethoscope")
                    }
                }
                .accessibilityIdentifier("diagnostics")
                NavigationLink(value: Page.licences) {
                    InkLabel("Licences", systemImage: "doc.text")
                }
                .accessibilityIdentifier("licences")
                Link(destination: Self.sourceCode) {
                    InkLabel("Source Code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .accessibilityIdentifier("source-code")
                ShowTipsAgainButton()
            } header: {
                SectionHeading("About")
            } footer: {
                Text("Klassik \(Self.version)")
                    .accessibilityIdentifier("app-version")
            }
        }
        .pageTitle(L("Settings"))
        // A failure of the device file is the one listening data notice.
        .alert(
            "Listening Data",
            isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })
        ) {
            Button("OK") { deleteError = nil }
        } message: {
            Text(deleteError ?? "")
        }
    }

    private var accent: Binding<AccentFamily> {
        Binding(get: { AccentChoice.shared.family }, set: { AccentChoice.shared.family = $0 })
    }

    /// The favourite changes that wait for the server. Diagnostics lists them.
    private var waitingChanges: String {
        let count = model.recordingOrder.pendingChanges.count
        return count == 0 ? "" : L("\(count) waiting")
    }

    /// Progress while the lookup runs, else the works that wait for the listener.
    private var lookupState: String {
        let enrichment = model.enrichment
        if let progress = enrichment.progress { return L("\(progress.done) of \(progress.total)") }
        let toConfirm = enrichment.summary(of: model.library.index).toConfirm.count
        if toConfirm > 0 { return L("\(toConfirm) to confirm") }
        switch model.sweep.state {
        case .running(let done, let total): return L("People \(done) of \(total)")
        case .paused: return L("Paused")
        case .idle, .upToDate: return ""
        }
    }
}

/// Delete Listening Data with its confirmation. The dialog hangs on the button, so iOS points its popover at the
/// row that the listener tapped.
private struct DeleteListeningDataButton: View {
    @Environment(AppModel.self) private var model
    @Binding var failure: String?
    @State private var confirms = false

    var body: some View {
        Button("Delete Listening Data", role: .destructive) { confirms = true }
            .accessibilityIdentifier("delete-listening-data")
            .confirmationDialog("Delete Listening Data?", isPresented: $confirms, titleVisibility: .visible) {
                Button("Delete Listening Data", role: .destructive) {
                    do { try model.deleteListeningData() } catch { failure = error.localizedDescription }
                }
            } message: {
                Text(
                    "This removes the favourite works, the listening notes, the recent searches and the changes that wait of this server and user from this iPhone. You cannot undo this."
                )
            }
    }
}

/// Albums of a set of tracks, to check what the filter lets through.
struct AlbumsView: View {
    let classical: Bool

    @Environment(AppModel.self) private var model

    private var albums: [WorkIndex.Album] {
        classical ? model.library.index.albums : model.library.otherAlbums
    }

    var body: some View {
        PageList {
            ForEach(albums) { album in
                NavigationLink(value: Page.album(album.id)) {
                    VStack(alignment: .leading) {
                        Text(album.title)
                            .ink()
                        RoleLines(lines: album.recording.names)
                            .ink()
                        Text(album.recording.facts(includingAlbum: false))
                            .typeStyle(.subheadline)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
                .itemActions(.album(album))
                .accessibilityIdentifier("album")
                .itemSeparator(first: album.id == albums.first?.id, last: album.id == albums.last?.id)
            }
        }
        .overlay {
            if albums.isEmpty { ContentUnavailableView("No Albums", systemImage: "square.stack") }
        }
        .pageTitle(classical ? L("Classical Albums") : L("Other Albums"))
    }
}

extension MovementNumbering {
    /// The name in the picker, in the app language, with an example of the numerals.
    fileprivate var label: String {
        switch self {
        case .off: L("Off")
        case .automatic: L("Automatic")
        case .roman: L("Roman (I, II, III)")
        case .arabic: L("Arabic (1, 2, 3)")
        }
    }
}

extension VolumeLeveling {
    /// The name in the picker, in the app language.
    fileprivate var label: String {
        switch self {
        case .album: L("Album")
        case .work: L("Work")
        case .track: L("Track")
        case .off: L("Off")
        }
    }
}
