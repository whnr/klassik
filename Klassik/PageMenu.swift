import SwiftUI

/// The items of the ⋯ menu of a page and of the long-press menu of a row. Every menu keeps one
/// order and leaves out what its page cannot do: queue, download, tags, notes file. A state changes the words of an
/// item and the line below it, never its place.
struct PageMenu: Equatable, Sendable {
    /// What the page or the row shows. A work has several recordings, so it has no download and no tags.
    /// The player menu holds the download and the tags of what plays: the playing item needs no queue items.
    enum Kind: Sendable {
        case recording, album, work, player
    }

    /// Where the download of a recording or an album is.
    enum Download: Equatable, Sendable {
        /// `bytes` is nil when the server did not give the size of every track.
        case notDownloaded(bytes: Int64?)
        /// An album of which the listener downloaded some recordings one by one.
        case partly(downloaded: Int, of: Int)
        case downloading(share: Double)
        case downloaded(bytes: Int64)
        /// The last try ended with an error, whose text is `reason`. The menu offers a new try.
        case failed(reason: String)
    }

    enum Action: String, Sendable {
        case play, playNext, addToQueue, download, cancelDownload, removeDownload, tags, exportNotes, importNotes

        /// UI tests find the items by these identifiers.
        var identifier: String {
            switch self {
            case .play: "menu-play"
            case .playNext: "play-next"
            case .addToQueue: "add-to-queue"
            case .download: "download"
            case .cancelDownload: "cancel-download"
            case .removeDownload: "remove-download"
            case .tags: "raw-tags"
            case .exportNotes: "export-notes"
            case .importNotes: "import-notes"
            }
        }
    }

    struct Item: Equatable, Identifiable, Sendable {
        var action: Action
        var title: String
        /// The line below the title. Every download state shows here, never above the item.
        var subtitle: String?
        var systemImage: String
        var isDestructive = false
        var isDisabled = false
        var id: Action { action }
    }

    /// Groups of items, top to bottom. The menu draws a divider between two groups.
    var sections: [[Item]]

    /// - Parameters:
    ///   - download: Ignored for a work.
    ///   - needsServer: True when the server is out of reach. Missing tracks then wait for the server.
    ///   - onThisIPhone: Every track is complete locally, so Download needs no server.
    ///   - play: Only the long-press menu of a row has it, on top. A page has its own Play button.
    ///   - notes: Only the page menu of a recording has the notes file, at the bottom. Notes sit on a recording,
    ///     never on a whole album or work.
    init(
        kind: Kind, download: Download, needsServer: Bool, onThisIPhone: Bool = false,
        play: Item? = nil, notes: Bool = false
    ) {
        sections = []
        if kind != .player {
            var queue = [
                Item(
                    action: .playNext, title: L("Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward"),
                Item(
                    action: .addToQueue, title: L("Add to Queue"),
                    systemImage: "text.line.last.and.arrowtriangle.forward"),
            ]
            if let play { queue.insert(play, at: 0) }
            sections.append(queue)
        }
        guard kind != .work else { return }
        sections.append([Self.item(for: download, needsServer: needsServer, onThisIPhone: onThisIPhone)])
        sections.append([Item(action: .tags, title: L("Tags and Grouping"), systemImage: "tag")])
        guard kind == .recording, notes else { return }
        sections.append([
            Item(action: .exportNotes, title: L("Export Notes"), systemImage: "square.and.arrow.up"),
            Item(action: .importNotes, title: L("Import Notes"), systemImage: "square.and.arrow.down"),
        ])
    }

    /// The first item of a row's long-press menu. The playing recording pauses and resumes, so its label says that.
    static func play(isPlaying: Bool, isPaused: Bool) -> Item {
        let play = PlayAction(isCurrent: isPlaying, isPaused: isPaused)
        return Item(action: .play, title: L(String.LocalizationValue(play.word())), systemImage: play.symbol)
    }

    private static func item(for download: Download, needsServer: Bool, onThisIPhone: Bool) -> Item {
        switch download {
        case .downloaded(let bytes):
            return Item(
                action: .removeDownload, title: L("Remove Download"), subtitle: L("Downloaded, \(size(bytes))"),
                systemImage: "trash", isDestructive: true)
        case .downloading(let share):
            let percent = "\(Int((share * 100).rounded(.down)))\u{00A0}%"
            return Item(
                action: .cancelDownload, title: L("Cancel Download"),
                subtitle: needsServer ? L("Continues when connected to the server") : L("Downloading, \(percent)"),
                systemImage: "xmark.circle")
        case .failed(let reason):
            return Item(
                action: .download, title: L("Download Again"),
                subtitle: needsServer ? L("Starts when connected to the server") : L("Failed: \(reason)"),
                systemImage: "arrow.clockwise.circle")
        case .notDownloaded, .partly:
            let line: String?
            if needsServer && !onThisIPhone {
                line = L("Starts when connected to the server")
            } else if case .partly(let done, let total) = download {
                line = L("\(done) of \(total) recordings downloaded")
            } else if case .notDownloaded(let bytes?) = download {
                line = size(bytes)
            } else {
                line = nil
            }
            return Item(
                action: .download, title: L("Download"), subtitle: line, systemImage: "arrow.down.circle")
        }
    }

    static func size(_ bytes: Int64) -> String {
        bytes.localizedByteCount()
    }

    /// The download state of a recording or an album.
    /// - Parameter parts: The recordings of an album, by ID. Empty for a recording.
    static func download(
        of recording: WorkIndex.Recording, parts: [String], downloads: [TrackStore.Download],
        progress: [String: Double], failures: [String: String] = [:], localBytes: Int64? = nil
    ) -> Download {
        if let stored = downloads.first(where: { $0.id == recording.id }) { return .downloaded(bytes: stored.bytes) }
        if let share = progress[recording.id] { return .downloading(share: share) }
        if let localBytes { return .notDownloaded(bytes: localBytes) }
        if let reason = failures[recording.id] { return .failed(reason: reason) }
        let stored = Set(downloads.map(\.id))
        let done = parts.filter(stored.contains).count
        if parts.count > 1, done > 0 { return .partly(downloaded: done, of: parts.count) }
        let sizes = recording.songs.map(\.size)
        guard !sizes.isEmpty, sizes.allSatisfy({ $0 != nil }) else { return .notDownloaded(bytes: nil) }
        return .notDownloaded(bytes: sizes.reduce(0) { $0 + ($1 ?? 0) })
    }
}

/// The items of a page menu as system menu buttons, one section for each group.
struct PageMenuItems: View {
    let menu: PageMenu
    let run: (PageMenu.Action) -> Void

    var body: some View {
        ForEach(Array(menu.sections.enumerated()), id: \.offset) { _, items in
            Section {
                ForEach(items) { item in
                    Button(role: item.isDestructive ? .destructive : nil) {
                        run(item.action)
                    } label: {
                        // A system menu reads a plain label: the first text is the title, a second text the line
                        // below it, the image the symbol. Inside a Label it drops the second text.
                        Text(item.title)
                        if let subtitle = item.subtitle { Text(subtitle) }
                        Image(systemName: item.systemImage)
                    }
                    .disabled(item.isDisabled)
                    .accessibilityIdentifier(item.action.identifier)
                }
            }
        }
    }
}

/// What a page menu or a row menu acts on.
struct PageMenuTarget {
    var kind: PageMenu.Kind
    /// For a work, its top recording: Play Next and Add to Queue queue it.
    var item: QueueItem
    var album: WorkIndex.Album?

    @MainActor func menu(_ model: AppModel, play: PageMenu.Item? = nil, notes: Bool = false) -> PageMenu {
        let tracks = model.tracks
        let needsServer = model.client == nil || model.immediateOffline.isOffline
        let onThisIPhone = model.onThisIPhone.isWhole(item.recording)
        let download = PageMenu.download(
            of: item.recording, parts: album?.parts.map(\.recordingID) ?? [], downloads: tracks.downloads,
            progress: tracks.progress, failures: tracks.failures,
            localBytes: needsServer && onThisIPhone ? tracks.completeBytes(of: item.recording) : nil)
        var play = play
        if needsServer, !model.onThisIPhone.hasAny(item.recording),
            model.playback.recording?.id != item.recording.id
        {
            play?.isDisabled = true
            play?.subtitle = RowDimming.spoken
        }
        var menu = PageMenu(
            kind: kind, download: download, needsServer: needsServer, onThisIPhone: onThisIPhone,
            play: play, notes: notes)
        if kind != .player, model.cannotStartQueue(with: item.recording) {
            for index in menu.sections[0].indices where menu.sections[0][index].action != .play {
                menu.sections[0][index].isDisabled = true
                menu.sections[0][index].subtitle = RowDimming.spoken
            }
        }
        return menu
    }

    /// Each action changes the state at once; the server work runs in the background.
    @MainActor func run(_ action: PageMenu.Action, model: AppModel, navigator: AppNavigator) {
        let tracks = model.tracks
        let recording = item.recording
        switch action {
        case .play: model.playback.play(item)
        case .playNext: model.playback.playNext(item)
        case .addToQueue: model.playback.addToQueue(item)
        case .download:
            if let client = model.client { tracks.download(recording, title: item.work.title, client: client) }
        case .cancelDownload: tracks.cancelDownload(recording.id)
        case .removeDownload:
            if let stored = tracks.downloads.first(where: { $0.id == recording.id }) { tracks.remove(stored) }
        case .tags:
            // The player lives above the tabs and hides the page below. The page opens in the tab below,
            // so the player closes first, as it does for every link of the player.
            navigator.closePlayer()
            navigator.open(.rawTags(work: item.work.id, recording: recording.id), in: navigator.selection)
        case .exportNotes, .importNotes:
            // The page menu button opens the share sheet and the file dialog; a row menu has no notes items.
            break
        }
    }
}

/// The ⋯ button at the top right of a recording, album or work page and of the player.
struct PageMenuButton: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let target: PageMenuTarget
    /// The player draws the button flat, in the size and tint of the system bar button, because its bar is no
    /// navigation bar. A page bar keeps the system button.
    var flat = false
    /// The recording page offers the notes file of its recording.
    var notes = false

    @State private var transfer = DataFileTransfer()

    var body: some View {
        Menu {
            PageMenuItems(menu: target.menu(model, notes: notes)) { action in
                switch action {
                case .exportNotes:
                    transfer.export(model.notesFile(of: target.item.recording, in: target.item.work))
                case .importNotes: transfer.isImporting = true
                default: target.run(action, model: model, navigator: navigator)
                }
            }
        } label: {
            if flat {
                // The size and the hit shape sit inside the label: a frame outside a Menu leaves the press area at
                // the size of the symbol.
                Image(systemName: "ellipsis")
                    .typeStyle(.body)
                    .frame(width: Measure.hitTarget, height: Measure.hitTarget)
                    .contentShape(.rect)
                    .accessibilityLabel("More")
            } else {
                Label("More", systemImage: "ellipsis")
            }
        }
        .accessibilityIdentifier("page-menu")
        .dataFileTransfer($transfer, failure: L("Notes Not Imported")) { data in
            let report = try model.importNotes(data, to: target.item.recording, in: target.item.work)
            return DataFileTransfer.Notice(title: L("Notes Imported"), message: report.lines)
        }
    }
}
