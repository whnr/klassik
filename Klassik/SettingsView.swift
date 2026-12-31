import KlassikEngine
import SwiftUI

/// Settings, in groups, in this order: Playback, Library, Colour, Advanced settings, About.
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
    @AppStorage(Setting.timelineSide.rawValue) private var timelineSide = TimelineSide.standard
    @AppStorage(Setting.separatesPartialWorks.rawValue) private var separatesPartial = true
    @State private var deleteError: String?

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
                NavigationLink(value: Page.classicalFilter) {
                    InkLabel("Classical Filter", systemImage: "line.3.horizontal.decrease.circle")
                }
                .accessibilityIdentifier("classical-filter")
                NavigationLink(value: Page.taggingGuide) {
                    InkLabel("How to Tag", systemImage: "tag")
                }
                .accessibilityIdentifier("tagging-guide")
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
                DeleteAllDataButton(failure: $deleteError)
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
        // The count or reset marker can fail before the deletion starts.
        .alert(
            "Could Not Delete All Data",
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
        let count = model.waitingFavourites.count
        return count == 0 ? "" : L("\(count) waiting")
    }

    /// Progress while the lookup runs, else the works that wait for the listener.
    private var lookupState: String {
        let enrichment = model.enrichment
        if let progress = enrichment.progress { return LookupStatus.text(progress) }
        let toConfirm = enrichment.summary(of: model.library.index).toConfirm.count
        if toConfirm > 0 { return L("\(toConfirm) to confirm") }
        switch model.sweep.state {
        case .running(let done, let total): return L("People \(done) of \(total)")
        case .paused: return L("Paused")
        case .idle, .upToDate: return ""
        }
    }
}

/// The confirmation hangs on the row, so iOS points its popover at the button.
private struct DeleteAllDataButton: View {
    @Environment(AppModel.self) private var model
    @Binding var failure: String?
    @State private var loss = DeviceDataReset.Loss()
    @State private var confirms = false

    var body: some View {
        Button("Delete All Data", role: .destructive) {
            loss = DeviceDataReset().loss()
            confirms = true
        }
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
