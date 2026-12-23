import SwiftUI

/// The name of the favourite action. On a favourite it takes the favourite away.
enum FavouriteAction {
    static func title(isSet: Bool) -> String { isSet ? L("Unfavourite") : L("Favourite") }
}

/// What a long press on one recording, album or work offers: Play, then the page menu of the item, then the
/// favourite.
struct ItemMenu {
    let item: QueueItem
    /// Only recordings and albums download, never a whole work.
    var downloads = false
    var favourite = false
    var favouriteWork = false
    var favouriteAlbum = false

    var hasFavourite: Bool { favourite || favouriteWork || favouriteAlbum }
    var albumID: String? { favouriteAlbum ? item.recording.songs.first?.albumId : nil }

    /// Only recordings and albums download and show tags; a work row queues its top recording.
    var kind: PageMenu.Kind {
        guard downloads else { return .work }
        return item.recording.isAlbum ? .album : .recording
    }

    /// The menu of a work. Its queue actions take the reference recording.
    @MainActor static func work(_ work: WorkIndex.Work?, order: RecordingOrder) -> ItemMenu? {
        work.flatMap { work in
            order.reference(of: work).map { ItemMenu(item: QueueItem(work: work, recording: $0), favouriteWork: true) }
        }
    }
}

/// The items of an item's long-press menu.
struct ItemMenuItems: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let menu: ItemMenu

    var body: some View {
        let target = PageMenuTarget(kind: menu.kind, item: menu.item, album: album)
        let player = model.playback
        let isPlaying = player.recording?.id == menu.item.recording.id
        let play = PageMenu.play(isPlaying: isPlaying, isPaused: player.isPaused)
        PageMenuItems(menu: target.menu(model, play: play)) {
            target.run($0, model: model, navigator: navigator)
        }
        // Rows have no fermata of their own to tap, so the favourite stays in their menu.
        if menu.hasFavourite { Section { ItemFavouriteButton(menu: menu) } }
    }

    /// The album of an album row: its menu says how many recordings of it are downloaded.
    private var album: WorkIndex.Album? {
        guard menu.kind == .album else { return nil }
        return menu.item.recording.albumKey.flatMap { model.library.album($0) }
    }
}

/// Favourite or Unfavourite for the item of a menu, in a swipe or a menu.
private struct ItemFavouriteButton: View {
    @Environment(AppModel.self) private var model
    let menu: ItemMenu

    var body: some View {
        let order = model.recordingOrder
        let item = menu.item
        let isSet: Bool
        if let albumID = menu.albumID {
            isSet = order.isFavourite(album: albumID)
        } else if menu.favouriteWork {
            isSet = order.isFavourite(item.work)
        } else {
            isSet = order.isFavourite(item.recording, of: item.work)
        }
        return Button {
            if let albumID = menu.albumID {
                order.toggleAtOnce(album: albumID)
            } else if menu.favouriteWork {
                order.toggleAtOnce(item.work)
            } else {
                order.toggleAtOnce(item.recording, of: item.work)
            }
        } label: {
            Label {
                Text(FavouriteAction.title(isSet: isSet))
            } icon: {
                Image(uiImage: FermataShape.icon)
            }
        }
        .accessibilityIdentifier("favourite-action")
        .accessibilityValue(isSet ? "Favourite" : "Not a favourite")
        .disabled(order.isSaving)
    }
}

/// The actions of a row that stands for one recording or one album. Trailing swipe: the queue. Leading swipe:
/// download and favourites. The long-press menu is `ItemMenuItems`.
private struct ItemActions: ViewModifier {
    @Environment(AppModel.self) private var model
    let menu: ItemMenu
    /// False where a sideways drag means something else: the row keeps only the long-press menu.
    let swipes: Bool
    /// False where the line carries its own menu, because a list row runs only the first context menu in it.
    let contextMenu: Bool

    private var item: QueueItem { menu.item }

    @ViewBuilder func body(content: Content) -> some View {
        if swipes {
            withMenu(
                content
                    .swipeActions(edge: .trailing) {
                        ForEach(SwipeSettings.actions(model.swipes.trailing)) { button(for: $0) }
                    }
                    .swipeActions(edge: .leading) {
                        ForEach(SwipeSettings.actions(model.swipes.leading)) { button(for: $0) }
                    })
        } else {
            withMenu(content)
        }
    }

    @ViewBuilder private func withMenu(_ content: some View) -> some View {
        if contextMenu {
            content.contextMenu { ItemMenuItems(menu: menu) }
        } else {
            content
        }
    }

    /// A row that cannot do an action leaves it out: works never download.
    @ViewBuilder private func button(for action: SwipeAction) -> some View {
        switch action {
        case .playNext:
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { playNext() }
                .tint(Palette.swipePlayNext.color)
        case .addToQueue:
            Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { addToQueue() }
                .tint(Palette.swipeAddToQueue.color)
        case .download:
            if menu.downloads { downloadButton.tint(Palette.swipeDownload.color) }
        case .favourite:
            if menu.hasFavourite { ItemFavouriteButton(menu: menu).tint(Palette.swipeFavourite.color) }
        }
    }

    @ViewBuilder private var downloadButton: some View {
        let tracks = model.tracks
        if let download = tracks.downloads.first(where: { $0.id == item.recording.id }) {
            Button("Remove Download", systemImage: "trash") { tracks.remove(download) }
        } else if tracks.progress[item.recording.id] != nil {
            Button("Cancel Download", systemImage: "xmark") { tracks.cancelDownload(item.recording.id) }
        } else {
            // A plain glyph, as the queue actions have: a circled glyph draws as a ring inside the pill.
            let title = tracks.failures[item.recording.id] == nil ? L("Download") : L("Download Again")
            Button(title, systemImage: "arrow.down") {
                if let client = model.client {
                    tracks.download(item.recording, title: item.work.title, client: client)
                }
            }
        }
    }

    private func playNext() {
        model.playback.playNext(item)
    }

    private func addToQueue() {
        model.playback.addToQueue(item)
    }
}

extension View {
    @ViewBuilder func itemActions(
        _ item: QueueItem?, downloads: Bool = false, favourite: Bool = false, favouriteWork: Bool = false,
        favouriteAlbum: Bool = false, swipes: Bool = true
    ) -> some View {
        itemActions(
            item.map {
                ItemMenu(
                    item: $0, downloads: downloads, favourite: favourite, favouriteWork: favouriteWork,
                    favouriteAlbum: favouriteAlbum)
            }, swipes: swipes)
    }

    /// With `contextMenu` false the row keeps only the swipes.
    @ViewBuilder func itemActions(_ menu: ItemMenu?, swipes: Bool = true, contextMenu: Bool = true) -> some View {
        if let menu {
            modifier(ItemActions(menu: menu, swipes: swipes, contextMenu: contextMenu))
        } else {
            self
        }
    }

    /// The actions of a row that stands for one work. The queue actions take its reference recording.
    func workActions(_ work: WorkIndex.Work?, order: RecordingOrder, swipes: Bool = true) -> some View {
        itemActions(ItemMenu.work(work, order: order), swipes: swipes)
    }
}

/// The actions of a row that stands for a composer or performer: Favourite only. The owner chose one fixed
/// action, so the Swipe Actions setting does not change it. A person without a server ID has no action.
@MainActor struct PersonActions {
    let name: String
    let order: RecordingOrder

    var actions: [SwipeAction] { order.artist(named: name) == nil ? [] : [.favourite] }
    var isSet: Bool { order.isFavourite(person: name) }

    func title(of action: SwipeAction) -> String {
        action == .favourite ? FavouriteAction.title(isSet: isSet) : action.title
    }

    func run(_ action: SwipeAction) {
        if action == .favourite { order.toggleAtOnce(person: name) }
    }
}

/// Puts the person actions on the leading swipe and in the long-press menu of a list row.
private struct PersonRowActions: ViewModifier {
    @Environment(AppModel.self) private var model
    let name: String

    func body(content: Content) -> some View {
        let actions = PersonActions(name: name, order: model.recordingOrder)
        content
            .swipeActions(edge: .leading) {
                PersonActionButtons(actions: actions, tint: Palette.swipeFavourite.color)
            }
            .contextMenu { PersonActionButtons(actions: actions) }
    }
}

/// One button for each person action, in a swipe or a menu.
struct PersonActionButtons: View {
    @Environment(AppModel.self) private var model
    let actions: PersonActions
    var tint: Color?

    var body: some View {
        ForEach(actions.actions) { action in
            let button = Button {
                actions.run(action)
            } label: {
                Label {
                    Text(actions.title(of: action))
                } icon: {
                    Image(uiImage: FermataShape.icon)
                }
            }
            .accessibilityIdentifier("favourite-action")
            .accessibilityValue(actions.isSet ? "Favourite" : "Not a favourite")
            .disabled(model.recordingOrder.isSaving)
            if let tint {
                button.tint(tint)
            } else {
                button
            }
        }
    }
}

extension View {
    /// `name` is nil for a row that stands for no person; such a row keeps no actions.
    @ViewBuilder func personActions(_ name: String?) -> some View {
        if let name {
            modifier(PersonRowActions(name: name))
        } else {
            self
        }
    }
}

extension RecordingOrder {
    /// A favourite changes its mark and its place in the list at once, with no animation. The server call follows.
    func toggleAtOnce(_ recording: WorkIndex.Recording, of work: WorkIndex.Work) {
        guard let confirm = withoutAnimation({ begin(recording, of: work) }) else { return }
        Task { await confirm() }
    }

    func toggleAtOnce(_ work: WorkIndex.Work) {
        withoutAnimation { toggle(work) }
    }

    func toggleAtOnce(album id: String) {
        guard let confirm = withoutAnimation({ begin(album: id) }) else { return }
        Task { await confirm() }
    }

    func toggleAtOnce(person name: String) {
        guard let confirm = withoutAnimation({ begin(person: name) }) else { return }
        Task { await confirm() }
    }
}

/// Runs a change with no animation, also inside a swipe action or a button that animates.
@MainActor func withoutAnimation<Result>(_ change: () -> Result) -> Result {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    return withTransaction(transaction, change)
}

struct WorkRow: View {
    @Environment(AppModel.self) private var model
    let work: WorkIndex.Work
    @ScaledMetric(space: .inGroup) private var gap: CGFloat

    var body: some View {
        if let album = work.albumKey.flatMap({ model.library.index.album($0) }) {
            NavigationLink(value: Page.album(album.id)) {
                VStack(alignment: .leading, spacing: gap) {
                    MarkedTitle(title: album.title, isFavourite: model.recordingOrder.isFavourite(album: album.id))
                        .ink()
                    Text(WorkIndex.Recording.count(album.tracks.count, "track"))
                        .typeStyle(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                .rowDimmed(model.rowDimming.dims(.album(album.id)))
            }
            .itemActions(album.item, downloads: true, favouriteAlbum: true)
            .accessibilityIdentifier("album")
        } else {
            NavigationLink(value: Page.work(work.id)) {
                VStack(alignment: .leading, spacing: gap) {
                    MarkedTitle(title: work.title, isFavourite: model.recordingOrder.isFavourite(work))
                        .ink()
                    Text(Self.detail(of: work, composed: model.enrichment.composed(work)?.span.text))
                        .typeStyle(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                .rowDimmed(model.rowDimming.dims(.work(work.id)))
            }
            .workActions(work, order: model.recordingOrder)
            .accessibilityIdentifier("work")
        }
    }

    /// The one line under the title: when the work was composed, then the recordings, as
    /// "Composed 1844, 1 recording". The track titles stay on the work page: in a list they
    /// repeat the title or name one movement.
    nonisolated static func detail(of work: WorkIndex.Work, composed: String?) -> String {
        let recordings = WorkIndex.Recording.count(work.recordings.count, "recording")
        guard let composed else { return recordings }
        return L("Composed\u{00A0}\(composed), \(recordings)")
    }
}

/// The work cover and composer lead the playback capsules and recording list, as work.html draws them.
struct WorkView: View {
    @Environment(AppModel.self) private var model
    let work: WorkIndex.Work

    @AppStorage(ComposerWorks.separatesPartialKey) private var separatesPartial = true

    private var lists: (recordings: [RecordingOrder.Row], partial: [RecordingOrder.Row]) {
        model.recordingOrder.lists(of: work, separatingPartial: separatesPartial)
    }

    private var reference: WorkIndex.Recording? {
        model.recordingOrder.reference(
            of: work, separatingPartial: separatesPartial,
            onThisIPhone: model.offline.isOffline ? model.onThisIPhone : nil)
    }

    var body: some View {
        PageList {
            FavouriteTitle(
                title: work.title, isSet: model.recordingOrder.isFavourite(work),
                action: { model.recordingOrder.toggleAtOnce(work) }
            )
            .disabled(model.recordingOrder.isSaving)
            .typeStyle(Layout.pageTitle)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("favourite-work")
            .listRowSeparator(.hidden)
            .pageEdges(top: Layout.headTop, bottom: Layout.metaTop)
            WorkHeader(work: work)
                .listRowSeparator(.hidden)
                .pageEdges(bottom: Layout.headBottom)
            if let recording = reference {
                let player = model.playback
                // While any recording of the work plays, the pill pauses it. Else it plays the top of the list.
                let playsThisWork = player.item?.work.id == work.id
                HStack(spacing: Layout.buttonRowGap) {
                    Button {
                        if playsThisWork {
                            player.togglePause()
                        } else {
                            player.play(queue: [QueueItem(work: work, recording: recording)])
                        }
                    } label: {
                        CapsuleLabel(
                            title: playsThisWork ? (player.isPaused ? "Resume" : "Pause") : "Play top recording",
                            systemImage: playsThisWork && !player.isPaused ? "pause.fill" : "play.fill", filled: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("play-work")
                    .disabled(!playsThisWork && model.rowDimming.dims(.work(work.id)))
                    .accessibilityHint(model.rowDimming.dims(.work(work.id)) ? RowDimming.spoken : "")
                }
                .listRowSeparator(.hidden)
                .pageEdges(top: Layout.buttonRowTop)
                if model.rowDimming.dims(.work(work.id)) {
                    OfflinePlaybackReason()
                        .listRowSeparator(.hidden)
                        .pageEdges(top: Layout.offlineReasonTop)
                }
            }

            let lists = lists
            if !lists.recordings.isEmpty || lists.partial.isEmpty {
                recordingsSection("Recordings", rows: lists.recordings, footnote: lists.partial.isEmpty)
            }
            if !lists.partial.isEmpty {
                recordingsSection("Partial recordings", rows: lists.partial, footnote: true)
            }
        }
        .navigationTitle(work.title)
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.pageHeading, "")
        .toolbar {
            // The menu queues the recording that Play plays: the top of the list.
            if let recording = reference {
                ToolbarItem(placement: .topBarTrailing) {
                    PageMenuButton(
                        target: PageMenuTarget(kind: .work, item: QueueItem(work: work, recording: recording)))
                }
            }
        }
        .onAppear {
            let lists = lists
            model.sweep.prefer(performers: (lists.recordings + lists.partial).flatMap(\.recording.performerNames))
        }
    }

    private func plays(_ recording: WorkIndex.Recording) -> Bool {
        guard let item = model.playback.item else { return false }
        return item.work.id == work.id && item.recording.id == recording.id
    }

    /// The footnote closes the last list only, so it appears once.
    @ViewBuilder private func recordingsSection(_ title: String, rows: [RecordingOrder.Row], footnote: Bool)
        -> some View
    {
        let dimming = model.rowDimming
        Section {
            CountedHeading(title, count: rows.count)
            ForEach(rows) { row in
                let recording = row.recording
                let isPlaying = plays(recording)
                let page = Page.recording(work: work.id, recording: recording.id)
                NavigationLink(value: page) {
                    RecordingRow(
                        recording: recording, isFavourite: row.isFavourite, reason: row.reason,
                        isPlaying: isPlaying
                    )
                    .rowDimmed(dimming.dims(page))
                }
                // The row draws its own trailing control on the top edge (specimen `.row.top`).
                .navigationLinkIndicatorVisibility(.hidden)
                // Tint identifies the playing recording while the listener browses.
                .playingRow(isPlaying)
                .itemActions(QueueItem(work: work, recording: recording), downloads: true, favourite: true)
                .accessibilityIdentifier("recording")
                .itemSeparator(first: row.id == rows.first?.id, last: row.id == rows.last?.id)
            }
            if footnote {
                Text("Favourite recordings come first. Then the newest.")
                    .typeStyle(Layout.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .listRowSeparator(.hidden)
                    .pageEdges(top: Layout.workFootTop + Layout.footTop)
            }
        }
    }
}

/// A section heading with its count in a lighter step: "Recordings (3)".
/// With `fold`, the heading is a button that folds its section; `fold` says whether the section is folded.
struct CountedHeading: View {
    @Environment(\.isPageList) private var isPageList
    let title: String
    let count: Int
    let fold: (isFolded: Bool, toggle: () -> Void)?
    let top: CGFloat

    init(
        _ title: String, count: Int, fold: (isFolded: Bool, toggle: () -> Void)? = nil,
        top: CGFloat = Layout.sectionTop
    ) {
        self.title = title
        self.count = count
        self.fold = fold
        self.top = top
    }

    var body: some View {
        Group {
            if let fold {
                Button(action: fold.toggle) {
                    HStack(alignment: .firstTextBaseline) {
                        heading
                        Image(systemName: fold.isFolded ? "chevron.right" : "chevron.down")
                            .typeStyle(.footnote)
                            .foregroundStyle(Palette.textSecondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                // A row of a list sends a tap anywhere on it to a bordered button.
                .buttonStyle(.borderless)
                .accessibilityIdentifier("section-fold")
                .accessibilityValue(fold.isFolded ? L("Folded") : L("Open"))
                .accessibilityHint(fold.isFolded ? L("Opens the section") : L("Folds the section"))
            } else {
                heading
            }
        }
        .pageSectionHeader(isPageList, top: top)
    }

    private var heading: some View {
        Text("\(Text(LocalizedStringKey(title))) \(Text("(\(count))").foregroundStyle(Palette.textSecondary))")
            .typeStyle(Layout.sectionHeading)
            .foregroundStyle(Palette.textPrimary)
            .textCase(nil)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: fold == nil ? .infinity : nil, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("section-heading")
    }
}

/// Under the title: the composer as a link, when the work was composed, and what the tracks add to the title.
private struct WorkHeader: View {
    @Environment(AppModel.self) private var model
    let work: WorkIndex.Work
    @ScaledMetric(space: .inGroup) private var gap: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: gap) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                PersonPageLink(page: .composer(work.composer), disclosure: false) {
                    Text(work.composer)
                }
                .buttonStyle(.plain)
                .linkStyle()
                .accessibilityIdentifier("work-composer")
                if work.isTagged {
                    composed
                }
            }
            .typeStyle(.subheadline)
            if !work.context.isEmpty {
                Text(work.context)
                    .typeStyle(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// When the work was composed, as plain text.
    private var composed: some View {
        let enrichment = model.enrichment
        let text =
            if let composed = enrichment.composed(work) {
                composed.span.text
            } else {
                enrichment.isRunning ? "…" : L("unknown")
            }
        return Text(", composed\u{00A0}\(text)")
            .foregroundStyle(Palette.textSecondary)
            .accessibilityIdentifier("composed")
    }
}

/// A recording on the work page: the principal names first, then the ensembles and other names, then the facts in
/// prose. No role labels, and no truncation: a long name wraps.
private struct RecordingRow: View {
    let recording: WorkIndex.Recording
    let isFavourite: Bool
    let reason: String?
    let isPlaying: Bool
    @Environment(AppModel.self) private var model
    @ScaledMetric(relativeTo: .body) private var cover = Layout.rowCover
    @ScaledMetric(space: .inGroup) private var gap: CGFloat
    @ScaledMetric(relativeTo: .body) private var fermataGap = Layout.fermataGap * TypeStyle.body.size

    /// The conductor and soloists tell recordings apart. Without them the ensembles lead.
    private var lead: [String] {
        let people = recording.principalNames.filter { $0.kind != .ensemble }
        return (people.isEmpty ? recording.principalNames : people).flatMap(\.names)
    }

    private var rest: [String] {
        let people = recording.principalNames.filter { $0.kind != .ensemble }
        let ensembles = people.isEmpty ? [] : recording.principalNames.filter { $0.kind == .ensemble }
        return (ensembles + recording.otherNames).flatMap(\.names)
    }

    var body: some View {
        HStack(alignment: .top, spacing: Layout.rowGap) {
            CoverImage(song: recording.songs.first, points: cover)
                .frame(width: cover, height: cover)
                .clipShape(.rect(cornerRadius: Layout.coverCorner))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: gap) {
                title
                if !rest.isEmpty {
                    Text(Roles.Line.list(rest))
                        .typeStyle(.subheadline)
                        .ink()
                }
                Text(recording.facts())
                    .typeStyle(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
                if let reason {
                    Text(reason).typeStyle(.footnote).foregroundStyle(Palette.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Every row keeps the room of the round button, so the playing row tints in place and its text does not
            // rewrap.
            Group {
                if isPlaying {
                    slot
                } else {
                    Image(systemName: "chevron.right")
                        .typeStyle(.footnote)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textTertiary)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: Layout.roundButton, alignment: .trailing)
        }
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: fermataGap) {
            Text(lead.isEmpty ? recording.album : Roles.Line.list(lead))
                .ink()
                .fixedSize(horizontal: false, vertical: true)
            if isFavourite {
                FermataMark(isSet: true)
            }
        }
    }

    /// The round button of the playing row pauses and resumes it, so the listener need not leave the page.
    private var slot: some View {
        let player = model.playback
        return Button {
            player.togglePause()
        } label: {
            Image(systemName: player.isPaused ? "play.fill" : "pause.fill")
                .typeStyle(.caption1)
                .foregroundStyle(Palette.tint)
                .frame(width: Layout.roundButton, height: Layout.roundButton)
                .background(Palette.fillQuiet, in: .circle)
                .contentShape(.rect.inset(by: (Layout.roundButton - Measure.hitTarget) / 2))
                // The button must not make the row taller than its text (specimen `.row .round`).
                .padding(.vertical, Layout.roundInRow)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(player.isPaused ? "Resume" : "Pause")
        .accessibilityIdentifier("recording-slot")
    }
}

/// The page of a recording or album, and the content of the player overlay: the header holds what every
/// track shares, and a row holds what differs. Only the overlay is the player. It alone shows the playing
/// row with its playback bar, and the next queue item at its end.
struct RecordingView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let work: WorkIndex.Work
    let recording: WorkIndex.Recording
    /// Set on the album page, which lists the tracks of the album.
    var album: WorkIndex.Album?
    var isOverlay = false
    /// The drag that the heading of the player takes to close it. Set on the overlay only.
    var closeDrag: PlayerCloseDrag?
    /// The rows that the listener opened, by track position.
    @State private var opened: Set<Int> = []
    @State private var spell = QuietSpell()
    /// The note that the listener writes in the playing row. It stays while the listener scrubs.
    @State private var draft: NoteDraft?
    /// The notes that the listener deleted on this page, until their Undo runs out.
    @State private var removed = RemovedNotes()
    /// Where the notes of each row live, by track position.
    @State private var places: [NotePlace?] = []
    /// True while a drag that began with the rows at the top runs. Only such a drag closes the player.
    @State private var dragFromTop = false

    private var isPlayingThis: Bool { model.playback.recording?.id == recording.id }

    private var cannotPlay: Bool { model.offline.isOffline && !model.onThisIPhone.hasAny(recording) }

    /// The whole album, if it holds more than this recording.
    private var wholeAlbum: QueueItem? {
        guard !recording.isAlbum, let key = recording.songs.first?.albumKey,
            let whole = model.library.album(key), whole.tracks.count > recording.songs.count
        else { return nil }
        return whole.item
    }

    var body: some View {
        let player = model.playback
        let page = PlayerPage(recording: recording)
        let dimmed = model.rowDimming.dimmedTracks(of: recording)
        let numbering = player.movementNumbering
        let labels = album?.labels(numbering: numbering) ?? recording.labels(numbering: numbering)
        ScrollViewReader { proxy in
            PageList {
                Section {
                    hero(page)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    if isPlayingThis, let error = player.error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Palette.textPrimary)
                            .listRowSeparator(.hidden)
                    }
                }

                if let album, album.showsWorkHeadings {
                    ForEach(album.blocks) { block in
                        let range = block.start..<block.start + block.tracks.count
                        let widest = MovementTitle.widestNumber(of: labels[range])
                        Section {
                            heading(of: block)
                                .pageSectionHeader(true)
                            ForEach(Array(block.tracks.enumerated()), id: \.element.id) { offset, song in
                                movementRow(
                                    song, at: block.start + offset, page: page,
                                    label: labels[block.start + offset], widestNumber: widest,
                                    isDimmed: dimmed.contains(song.id),
                                    first: offset == 0, last: offset == block.tracks.count - 1
                                )
                            }
                        }
                    }
                } else {
                    // The rows follow the header with no heading.
                    let widest = MovementTitle.widestNumber(of: labels)
                    Section {
                        ForEach(Array(recording.songs.enumerated()), id: \.element.id) { index, song in
                            movementRow(
                                song, at: index, page: page, label: labels[index], widestNumber: widest,
                                isDimmed: dimmed.contains(song.id),
                                first: index == 0, last: index == recording.songs.count - 1)
                        }
                    }
                }

                if isOverlay { tail }
            }
            // A finger on the page, or a scroll that it started, holds the rows. The spell begins when the page is still.
            // A scroll by the app itself is not a touch. The list has no tap gesture of its own, so row controls keep their
            // taps. Each control touches the spell itself.
            .onScrollPhaseChange { old, phase, context in
                spell.touching(phase == .tracking || phase == .interacting || phase == .decelerating)
                // A drag that starts at the top and pulls past it closes the player, as a system sheet closes. A
                // drag that scrolls up to the top only bounces. The rubber band halves the drag, so 60 points of
                // pull ask for about 120 points of finger travel, the travel that closes the player at its handle.
                let pull = -(context.geometry.contentOffset.y + context.geometry.contentInsets.top)
                if phase == .interacting, old != .interacting { dragFromTop = pull >= -1 }
                if isOverlay, dragFromTop, old == .interacting, phase != .interacting, pull > 60 {
                    navigator.closePlayer()
                }
            }
            .onChange(of: model.isScrubbing) { _, scrubbing in spell.hold(scrubbing) }
            .onChange(of: draft != nil) { _, writing in spell.writing(writing) }
            // A deleted note offers Undo for a few seconds.
            .task(id: removed.deletes) {
                guard removed.latest != nil else { return }
                try? await Task.sleep(for: UndoBanner.stay)
                if !Task.isCancelled { removed.clear() }
            }
            .safeAreaInset(edge: .bottom) {
                if removed.latest != nil {
                    UndoBanner {
                        guard let gone = removed.takeLatest() else { return }
                        model.notes.restore(gone.note, at: gone.place)
                    }
                }
            }
            // Each second, after a quiet spell, the player brings the playing row back.
            .task(id: isOverlay && isPlayingThis) {
                guard isOverlay, isPlayingThis else { return }
                // Opening the player counts as a touch, so its header shows for one spell.
                spell.touch()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let movement = player.movement, recording.songs.indices.contains(movement),
                        spell.follow()
                    else { continue }
                    withAnimation(Motion.glide.animation(reduceMotion: reduceMotion)) {
                        proxy.scrollTo(recording.songs[movement].id, anchor: UnitPoint(x: 0.5, y: 0.2))
                    }
                }
            }
            // The bar moves from row to row in one motion, so the rows do not jump when a movement starts.
            .animation(
                Motion.inPlace.animation(reduceMotion: reduceMotion), value: isPlayingThis ? player.movement : nil)
        }
        // A name in the header or in a row opens its page in the place below, also from the overlay.
        .environment(
            \.openURL,
            OpenURLAction { url in
                guard let target = PageLink.page(url) else { return .systemAction }
                follow(target)
                return .handled
            }
        )
        // The hero draws the title, so the list draws no heading. The bar keeps the name for Back and VoiceOver.
        .environment(\.pageHeading, "")
        .navigationTitle(isOverlay ? "" : work.title)
        .navigationBarTitleDisplayMode(.inline)
        // The specimen page has no settings rows. The queue, the download, the tags and the notes file are in the page
        // menu.
        .toolbar {
            if !isOverlay {
                ToolbarItem(placement: .topBarTrailing) {
                    PageMenuButton(
                        target: PageMenuTarget(
                            kind: recording.isAlbum ? .album : .recording,
                            item: QueueItem(work: work, recording: recording), album: album),
                        notes: true)
                }
            }
        }
        .onAppear { model.sweep.prefer(performers: recording.performerNames) }
        .task(id: placesKey) { places = NotePlace.places(in: recording, index: model.library.index) }
    }

    /// Changes when a sync or a new classical filter can move a track to another recording.
    private var placesKey: String {
        "\(recording.id)|\(model.library.classical.count)|\(model.library.syncedAt?.timeIntervalSince1970 ?? 0)"
    }

    /// The favourite of the page: the album on an album page, else the recording (ADR 0013).
    private var favourite: FavouriteHeading? {
        let order = model.recordingOrder
        if recording.isAlbum {
            guard let id = recording.songs.first?.albumId else { return nil }
            return FavouriteHeading(
                isSet: order.isFavourite(album: id), action: { order.toggleAtOnce(album: id) },
                identifier: "favourite-album", isDisabled: order.isSaving)
        }
        return FavouriteHeading(
            isSet: order.isFavourite(recording, of: work), action: { order.toggleAtOnce(recording, of: work) },
            identifier: "favourite-recording", isDisabled: order.isSaving)
    }

    @ViewBuilder private var heroTitle: some View {
        if let favourite {
            FavouriteTitle(
                title: work.title, isSet: favourite.isSet, action: favourite.action, textIdentifier: "player-title"
            )
            .disabled(model.recordingOrder.isSaving)
            .accessibilityIdentifier(favourite.identifier)
        } else {
            Text(work.title).typeStyle(Layout.pageTitle).ink()
                .accessibilityIdentifier("player-title")
        }
    }

    /// The end of the player: the next queue item, or where the queue ends.
    @ViewBuilder private var tail: some View {
        let player = model.playback
        switch PlayerTail(isPlaying: isPlayingThis, upNext: player.upNext.map(\.id)) {
        case .next:
            if let next = player.upNext.first {
                Section {
                    SectionHeading("Next")
                    Button {
                        player.nextItem()
                    } label: {
                        NextItemRow(item: next)
                            .rowDimmed(model.offline.isOffline && !model.onThisIPhone.hasAny(next.recording))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("up-next")
                    .pageRow()
                }
            }
        case .endsHere:
            Section {
                SectionHeading("Next")
                Text("The queue ends here.")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: Measure.hitTarget, alignment: .leading)
                    .pageRow()
                    .accessibilityIdentifier("up-next-end")
            }
        case .nothing:
            EmptyView()
        }
    }

    /// The player is the overlay only. The page of the playing item shows no playing row.
    private var showsPlayer: Bool { isOverlay && isPlayingThis }

    /// The cover, the title, then what every track shares in centred lines, the facts and the Play buttons. Names with a page are links.
    @ViewBuilder private func hero(_ page: PlayerPage) -> some View {
        let content = heroContent(page)
        if let drag = closeDrag {
            // The zone covers the cover, the title, the subtitle and the names. The links in it keep their taps: the
            // pan begins only after a downward move.
            content.contentShape(.rect).gesture(drag.heroGesture)
        } else {
            content
        }
    }

    private func heroContent(_ page: PlayerPage) -> some View {
        VStack(spacing: Layout.heroGap) {
            heading()
            if let composer = page.composer {
                RoleLines(
                    lines: [Roles.Line(kind: .unlabelled, label: "", names: [composer])], alignment: .center,
                    style: .subheadline,
                    link: { _, name in model.library.index.composer(named: name) == nil ? nil : .composer(name) }
                )
                .ink()
                .accessibilityIdentifier("hero-composer")
            }
            RoleLines(lines: page.header, alignment: .center, style: .subheadline, link: headerLink)
                .ink()
                .accessibilityIdentifier("hero-roles")
            if !page.facts.isEmpty {
                Text(page.facts)
                    .typeStyle(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.top, Layout.heroFactsTop)
                    .accessibilityIdentifier("hero-facts")
            }
            actions
        }
        .multilineTextAlignment(.center)
        .keepsEveryLine()
        .frame(maxWidth: .infinity)
    }

    /// The cover and the title.
    @ViewBuilder private func heading() -> some View {
        CoverImage(
            song: isPlayingThis ? model.playback.coverSong : recording.songs.first,
            points: Layout.bigCover, playback: isPlayingThis, opensWhole: true
        )
        .frame(width: Layout.bigCover, height: Layout.bigCover)
        .clipShape(.rect(cornerRadius: Layout.bigCoverCorner))
        .accessibilityLabel("Cover")
        .accessibilityIdentifier("hero-cover")
        .padding(.bottom, Layout.bigCoverBottom)
        heroTitle
            .accessibilityAddTraits(.isHeader)
    }

    /// The album line opens the album; a performer with a page opens it.
    private func headerLink(_ line: Roles.Line, _ name: String) -> Page? {
        if line.kind == .other, line.label == "album" {
            guard let key = recording.songs.first?.albumKey, model.library.album(key) != nil else { return nil }
            return .album(key)
        }
        return model.library.index.performer(named: name) == nil ? nil : .performer(name)
    }

    /// A name in a row opens its page as in the header.
    private func rowLink(_ line: Roles.Line, _ name: String) -> Page? {
        if line.kind == .other, line.label == PlayerPage.composerLabel {
            return model.library.index.composer(named: name) == nil ? nil : .composer(name)
        }
        return model.library.index.performer(named: name) == nil ? nil : .performer(name)
    }

    /// A link of the overlay opens in the place below and closes the player. The player never owns a page stack.
    private func follow(_ target: Page) {
        let place = navigator.selection
        if isOverlay { navigator.closePlayer() }
        Task {
            // A person page waits for its local picture, as every person link does.
            await model.preparePortrait(for: target)
            navigator.open(target, in: place)
        }
    }

    /// Play and Play Album while the item does not play. While it plays, the page offers the player.
    /// The overlay shows neither.
    @ViewBuilder private var actions: some View {
        let player = model.playback
        if !isPlayingThis {
            // Play is the accent capsule; Play Album is muted beside it.
            HStack(spacing: Layout.buttonRowGap) {
                Button {
                    play(from: 0)
                } label: {
                    CapsuleLabel(title: "Play", systemImage: "play.fill", filled: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("play-recording")
                .disabled(cannotPlay)
                .accessibilityHint(cannotPlay ? RowDimming.spoken : "")
                if let wholeAlbum {
                    // The playing album pauses and resumes, so the button says that.
                    let playsAlbum = player.recording?.id == wholeAlbum.recording.id
                    let title = playsAlbum ? (player.isPaused ? L("Resume Album") : L("Pause Album")) : L("Play Album")
                    Button {
                        spell.touch()
                        player.play(wholeAlbum)
                    } label: {
                        CapsuleLabel(
                            title: title,
                            systemImage: playsAlbum && !player.isPaused ? "pause.fill" : "play.fill",
                            filled: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("play-album")
                    .disabled(
                        !playsAlbum && model.offline.isOffline && !model.onThisIPhone.hasAny(wholeAlbum.recording))
                }
            }
            .padding(.top, Layout.buttonRowTop)
            if cannotPlay {
                OfflinePlaybackReason(style: Layout.heroOfflineReason)
                    .padding(.top, Layout.offlineReasonTop)
            }
        } else if !isOverlay {
            Button {
                navigator.openPlayer()
            } label: {
                CapsuleLabel(title: "Show the player", systemImage: nil, filled: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("show-player")
            .modifier(ShareOfWidth(share: Layout.showPlayerShare))
            .padding(.top, Layout.showPlayerTop)
        }
    }

    /// A player link belongs to the place below the overlay. The player never owns a page stack.
    @ViewBuilder private func pageLink<Label: View>(to page: Page, @ViewBuilder label: () -> Label) -> some View {
        if isOverlay {
            Button {
                navigator.open(page, in: navigator.selection)
                navigator.closePlayer()
            } label: {
                // A plain button takes touches on drawn content only; the whole row must take them.
                label().contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: page) { label() }
        }
    }

    /// The work of a block opens its recording page, so the listener reaches the work from the disc.
    @ViewBuilder private func heading(of block: WorkIndex.Album.Block) -> some View {
        if let part = block.part {
            if let page = Page(albumPart: part, in: model.library) {
                pageLink(to: page) {
                    HStack {
                        SectionHeading(part.title)
                        Spacer()
                        if isOverlay {
                            Image(systemName: "chevron.right")
                                .foregroundStyle(Palette.textSecondary)
                                .accessibilityIdentifier("album-work-disclosure")
                        }
                    }
                }
                .accessibilityIdentifier("album-work")
            } else {
                SectionHeading(part.title)
            }
        }
    }

    /// One movement: its row, then the notes that the row shows as rows of their own, so that a swipe reaches each
    /// note, then, in the playing row, the control that adds a note.
    @ViewBuilder
    private func movementRow(
        _ song: Song, at index: Int, page: PlayerPage, label: MovementLabel, widestNumber: String?, isDimmed: Bool,
        first: Bool, last: Bool
    ) -> some View {
        let place = places.indices.contains(index) ? places[index] : nil
        let notes = place.map { model.notes.notes(at: $0) } ?? []
        let isPlaying = showsPlayer && model.playback.movement == index
        let isCurrent = isPlayingThis && !isOverlay && model.playback.movement == index
        let shown = isPlaying || opened.contains(index) ? notes : []
        let adds = isPlaying && place != nil
        MovementRow(
            song: song, movement: label, widestNumber: widestNumber,
            names: page.differing.indices.contains(index) ? page.differing[index] : [],
            link: rowLink,
            notes: notes,
            draft: draft?.row == index ? draft : nil,
            isPlaying: isPlaying,
            isCurrent: isCurrent,
            isOpen: opened.contains(index),
            isDimmed: isDimmed,
            toggle: {
                spell.touch()
                if opened.contains(index) { opened.remove(index) } else { opened.insert(index) }
            },
            play: { play(from: index) },
            touch: { spell.touch() },
            jump: { note, plays in jump(to: note, row: index, plays: plays) }
        )
        .playingRow(isCurrent)
        .id(song.id)
        .itemSeparator(first: first, last: last || !shown.isEmpty || adds)
        if let place {
            ForEach(shown) { note in
                let closes = note.id == shown.last?.id && !adds
                NoteRow(
                    note: note, row: index, canMark: isPlaying,
                    draft: $draft,
                    elapsed: elapsed,
                    save: { model.notes.save($0, at: place) },
                    touching: { spell.touchingNote($0) },
                    jump: { plays in jump(to: note, row: index, plays: plays) },
                    delete: {
                        spell.touch()
                        if model.notes.remove(note, at: place) { removed.add(note, at: place) }
                    }
                )
                // Two notes stand one note gap apart; the last one ends the movement with the row inset.
                .pageEdges(top: Layout.noteRowPadding, bottom: closes ? Layout.rowPadding : Layout.noteRowPadding)
                .playingRow(isCurrent)
                .itemSeparator(first: true, last: note.id != shown.last?.id || adds || last)
            }
            if adds {
                NoteEditor(
                    draft: $draft,
                    row: index, place: place, elapsed: elapsed, rule: !last
                )
                .pageEdges(top: Layout.noteRowPadding, bottom: Layout.rowPadding)
                .playingRow(isCurrent)
                .itemSeparator(first: true, last: true)
            }
        }
    }

    /// The playing time of the playing movement.
    private func elapsed() -> Double { model.playback.progress?.elapsed ?? model.playback.position }

    private func play(from index: Int) {
        spell.touch()
        opened.removeAll()
        model.playback.play(QueueItem(work: work, recording: recording), from: index)
    }

    /// A tap on a note mark moves to its time; a tap on the time in a note row also plays. A note of a page that
    /// does not play starts that page there.
    private func jump(to note: ListeningNote, row: Int, plays: Bool) {
        spell.touch()
        let player = model.playback
        if isPlayingThis && !plays {
            player.seek(movement: row, to: note.at)
        } else {
            player.play(QueueItem(work: work, recording: recording), from: row, at: note.at)
        }
    }
}

/// One movement or track. A row that does not play has a faint play button at its trailing edge. It opens only when
/// it holds names that differ from the header or listening notes, and then shows the disclosure chevron. The playing
/// row stays open, holds the only playback bar and takes a new note.
private struct MovementRow: View {
    @Environment(AppModel.self) private var model
    let song: Song
    let movement: MovementLabel
    /// The widest movement number of the work, which sets the width of the number column.
    let widestNumber: String?
    /// The names that differ from the header.
    let names: [Roles.Line]
    /// The page of a name, if it has one.
    let link: (Roles.Line, String) -> Page?
    let notes: [ListeningNote]
    /// The note that the listener writes in this row, shown as a draft mark on the bar.
    let draft: NoteDraft?
    let isPlaying: Bool
    /// The movement that plays while the page shows the recording: it keeps its row and its button pauses it.
    let isCurrent: Bool
    let isOpen: Bool
    /// Offline, the recording of the movement is not on this iPhone.
    let isDimmed: Bool
    let toggle: () -> Void
    let play: () -> Void
    let touch: () -> Void
    /// Moves to a note; true also plays.
    let jump: (ListeningNote, Bool) -> Void
    @ScaledMetric(space: .m) private var gap: CGFloat

    private var hasNames: Bool { names.contains { !$0.names.isEmpty } }
    private var opens: Bool { hasNames || !notes.isEmpty }
    private var spokenTitle: String { isDimmed ? "\(movement.inline), \(RowDimming.spoken)" : movement.inline }

    var body: some View {
        if isPlaying {
            playing
        } else {
            VStack(alignment: .leading, spacing: gap) {
                HStack {
                    head.rowInkDimmed(isDimmed)
                    playButton
                }
                if opens && isOpen {
                    if hasNames {
                        RoleLines(lines: names, style: .subheadline, link: link)
                            .ink()
                            .rowInkDimmed(isDimmed)
                    }
                }
            }
        }
    }

    /// The title and the duration. A row with nothing to show is plain text, so a tap does nothing.
    @ViewBuilder private var head: some View {
        if opens {
            Button(action: toggle) { label }
                .buttonStyle(.still)
                .accessibilityHint(hint)
        } else {
            label
        }
    }

    private var hint: String {
        switch (isOpen, hasNames, notes.isEmpty) {
        case (true, true, true): return L("Hides the names")
        case (true, true, false): return L("Hides the names and notes")
        case (true, false, _): return L("Hides the notes")
        case (false, true, true): return L("Shows the names")
        case (false, true, false): return L("Shows the names and notes")
        case (false, false, _): return L("Shows the notes")
        }
    }

    private var label: some View {
        HStack {
            MovementTitle(label: movement, widestNumber: widestNumber, style: .body, spoken: spokenTitle)
            if let duration = song.duration {
                Text(Duration.seconds(duration).localizedTime(.minuteSecond))
                    .foregroundStyle(Palette.textSecondary)
            }
            if opens {
                Image(systemName: "chevron.right")
                    .typeStyle(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.tint)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .motion(.inPlace, value: isOpen)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
    }

    private var playButton: some View {
        let player = model.playback
        let pauses = isCurrent && !player.isPaused
        return Button {
            if isCurrent { player.togglePause() } else { play() }
        } label: {
            Image(systemName: pauses ? "pause.fill" : "play.fill")
                .typeStyle(.caption1)
                .foregroundStyle(isCurrent ? Palette.tint : Palette.textSecondary)
                .frame(width: Layout.roundButton, height: Layout.roundButton)
                .background(Palette.fillQuiet, in: .circle)
                // The circle, not its hit frame, ends on the page edge, as the specimen `.round` does.
                .frame(width: Measure.hitTarget, height: Measure.hitTarget, alignment: .trailing)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isCurrent ? (player.isPaused ? "Resume" : "Pause") : "Play from here")
        .accessibilityIdentifier(isCurrent ? "movement-slot" : "play-movement")
        .disabled(isDimmed && !isCurrent)
        .accessibilityHint(isDimmed ? RowDimming.spoken : "")
    }

    /// The playing row: its title, the names that differ, the playback bar with the note marks and the controls.
    /// Its notes and the control that adds a note follow as rows of their own.
    private var playing: some View {
        let player = model.playback
        return VStack(alignment: .leading, spacing: gap) {
            // The bold title marks the playing row. VoiceOver hears it too.
            MovementTitle(
                label: movement, widestNumber: widestNumber, style: .headline, spoken: L("Now playing, \(spokenTitle)")
            )
            .rowInkDimmed(isDimmed)
            RoleLines(lines: names, style: .subheadline, link: link)
                .ink()
            PlaybackProgress(player: player, notes: notes, draft: draft, jump: { jump($0, false) })
            PlayerControls(player: player, touch: touch)
        }
        .accessibilityIdentifier("movement")
    }
}

/// The controls of the playing row, centred in ink. Next Work and Stop follow
/// Next: the specimen has neither, but the queue needs them.
private struct PlayerControls: View {
    let player: PlaybackSession
    let touch: () -> Void
    @ScaledMetric(relativeTo: .title2) private var icon = Layout.playerControlIcon
    @ScaledMetric(relativeTo: .title2) private var mainIcon = Layout.playerMainIcon

    var body: some View {
        HStack(spacing: 0) {
            control("Previous", "backward.fill") { player.previous() }
            gap
            control(player.isPaused ? "Resume" : "Pause", player.isPaused ? "play.fill" : "pause.fill", main: true) {
                player.togglePause()
            }
            gap
            control("Next", "forward.fill") { player.next() }
                .disabled(!player.hasNext)
            gap
            control("Next Work", "forward.end.fill") { player.nextItem() }
                .disabled(player.upNext.isEmpty)
            gap
            control("Stop", "stop.fill") { player.stop() }
        }
        .frame(maxWidth: .infinity)
        .buttonStyle(.borderless)
    }

    /// The specimen gap, closed on a narrow row so that all controls fit.
    private var gap: some View {
        Spacer(minLength: 0).frame(maxWidth: Layout.playerControlGap)
    }

    private func control(
        _ title: String, _ systemImage: String, main: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Control(title: title, systemImage: systemImage, size: main ? mainIcon : icon) {
            touch()
            action()
        }
    }

    /// An explicit ink replaces the dimming of a disabled button, so an off control takes the disabled colour.
    private struct Control: View {
        @Environment(\.isEnabled) private var isEnabled
        let title: String
        let systemImage: String
        let size: CGFloat
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: size))
                    .foregroundStyle(isEnabled ? Palette.textPrimary : Palette.textTertiary)
                    .frame(width: Measure.hitTarget, height: Measure.hitTarget)
                    .contentShape(.rect)
            }
            .accessibilityLabel(LocalizedStringKey(title))
        }
    }
}

/// The one toast of the app: a contrasting pill that offers Undo after a note is deleted. It sits centred in the
/// content area beside the timeline, above the tab bar, and its message and action share one font size.
/// css: specimen.css .toast | .toast .box
private struct UndoBanner: View {
    /// How long Undo is offered after the last delete. The UI walk holds it with `-holdUndo`: a slow runner needs
    /// longer than the toast stays to tap two Undos.
    static var stay: Duration {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-holdUndo") { return .seconds(60) }
        #endif
        return .seconds(6)
    }

    let undo: () -> Void
    @ScaledMetric(space: .m) private var gap: CGFloat
    @ScaledMetric(space: .l) private var side: CGFloat

    var body: some View {
        HStack(spacing: gap) {
            Text("Note deleted")
            Button("Undo", action: undo)
                .fontWeight(.semibold)
                .buttonStyle(.borderless)
                .foregroundStyle(Palette.backgroundPage)
                .accessibilityIdentifier("undo-note")
        }
        .typeStyle(.subheadline)
        .foregroundStyle(Palette.backgroundPage)
        .padding(.vertical, gap)
        .padding(.horizontal, side)
        .background(Palette.textPrimary, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("note-deleted")
        .frame(maxWidth: .infinity)
        .pagePadding()
        .padding(.bottom, gap)
    }
}

/// One note, earliest first, as a row of its own, so that a swipe reaches it. The time is a prefix in the tint: a
/// tap on it moves there and plays. A tap on the text edits the note in place. A swipe deletes it; Undo follows.
private struct NoteRow: View {
    let note: ListeningNote
    let row: Int
    /// True in the playing row: only there can the listener set a time from the playing time.
    let canMark: Bool
    @Binding var draft: NoteDraft?
    let elapsed: () -> Double
    let save: (NoteDraft) -> Bool
    let touching: (Bool) -> Void
    let jump: (Bool) -> Void
    let delete: () -> Void
    @ScaledMetric(space: .s) private var gap: CGFloat

    var body: some View {
        if let current = draft, current.row == row, current.editing == note.id {
            // A container keeps the identifiers of its controls inside the row's identifier.
            NoteDraftForm(draft: $draft, canMark: canMark, elapsed: elapsed, save: save)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("note-editor")
        } else {
            HStack(alignment: .firstTextBaseline, spacing: gap) {
                Button(ListeningNotes.time(of: note)) { jump(true) }
                    .monospacedDigit()
                    .linkStyle()
                    .accessibilityLabel("Play from \(ListeningNotes.time(of: note))")
                    .accessibilityIdentifier("note-time")
                Button {
                    draft = NoteDraft.opening(note, row: row, over: draft)
                } label: {
                    Text(note.text)
                        .ink()
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .accessibilityHint("Edits the note")
                .accessibilityIdentifier("note-text")
            }
            .buttonStyle(.borderless)
            .typeStyle(Layout.noteText)
            .frame(minHeight: Layout.noteLineHeight, alignment: .top)
            // A horizontal swipe is no scroll, so the scroll phase misses it. A SwiftUI drag on the row would compete
            // with the swipe, so the touch is watched from UIKit.
            .background(RowTouch(changed: touching))
            .onDisappear { touching(false) }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            }
        }
    }
}

/// Reports a finger on the list row that holds it. The watcher only observes: row buttons and the swipe keep their touches.
private struct RowTouch: UIViewRepresentable {
    let changed: (Bool) -> Void

    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) { view.changed = changed }

    final class Probe: UIView {
        var changed: (Bool) -> Void = { _ in }
        private var watch: UILongPressGestureRecognizer?
        private let both = Together()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let watch { watch.view?.removeGestureRecognizer(watch) }
            watch = nil
            var up = superview
            while let view = up, !(view is UICollectionViewCell) { up = view.superview }
            guard window != nil, let cell = up else { return }
            let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed))
            press.minimumPressDuration = 0
            press.allowableMovement = .greatestFiniteMagnitude
            press.cancelsTouchesInView = false
            press.delegate = both
            cell.addGestureRecognizer(press)
            watch = press
        }

        @objc private func pressed(_ press: UILongPressGestureRecognizer) {
            switch press.state {
            case .began: changed(true)
            case .ended, .cancelled: changed(false)
            default: break
            }
        }
    }

    final class Together: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }
    }
}

/// "Add a note here", then the new note in the row: never a modal. The note stays open until Save or Return,
/// so the listener can scrub the bar or the timeline to find the end.
private struct NoteEditor: View {
    @Binding var draft: NoteDraft?
    let row: Int
    let place: NotePlace
    /// The playing time of the row.
    let elapsed: () -> Double
    /// The row ends with a hairline above the next movement.
    let rule: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        // A container keeps the identifiers of its controls inside the row's identifier.
        VStack(alignment: .leading, spacing: 0) {
            editor
                .frame(maxWidth: .infinity, alignment: .leading)
            if rule {
                Divider().overlay(Palette.separator).padding(.top, Layout.rowPadding)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("note-editor")
    }

    @ViewBuilder private var editor: some View {
        if let current = draft, current.row == row, current.editing == nil {
            NoteDraftForm(
                draft: $draft, canMark: true, elapsed: elapsed, save: { model.notes.save($0, at: place) })
        } else {
            Button("Add a note here") { draft = NoteDraft(row: row, at: elapsed()) }
                .typeStyle(Layout.noteText)
                .frame(minHeight: Layout.noteLineHeight, alignment: .top)
                .linkStyle()
                .buttonStyle(.borderless)
                // One note is open at a time, in any row: Save or Cancel it first.
                .disabled(draft != nil)
                .accessibilityIdentifier("add-note")
        }
    }
}

/// The open note: its time, its text and its buttons. "Start here" and "End here" take the playing time, so they
/// show only in the playing row; the listener scrubs to find the second. New and edited notes share this layout.
private struct NoteDraftForm: View {
    @Environment(AppModel.self) private var model
    @Binding var draft: NoteDraft?
    let canMark: Bool
    let elapsed: () -> Double
    /// Keeps the draft. False when the device file refused it, and the draft stays open.
    let save: (NoteDraft) -> Bool
    @FocusState private var isWriting: Bool
    @ScaledMetric(space: .xs) private var lineGap: CGFloat
    @ScaledMetric(space: .s) private var gap: CGFloat

    var body: some View {
        if let current = draft {
            VStack(alignment: .leading, spacing: lineGap) {
                // Top alignment: an empty field reports a first baseline a line off, so a baseline alignment would
                // move the time when the first character comes. Both have the same font, so the tops share a baseline.
                HStack(alignment: .top, spacing: gap) {
                    Text(ListeningNotes.time(at: current.at, end: current.end))
                        .typeStyle(Layout.noteText)
                        .monospacedDigit()
                        .foregroundStyle(Palette.tint)
                        .accessibilityIdentifier("note-draft-time")
                    // The field has the font and the place of the note text and grows with its lines. Return saves.
                    TextField("Write the note", text: text, axis: .vertical)
                        .typeStyle(Layout.noteText)
                        .foregroundStyle(Palette.textPrimary)
                        .tint(Palette.tint)
                        .focused($isWriting)
                        .background(NoteKeyboard())
                        .submitLabel(.done)
                        .onSubmit(commit)
                        .overlay(alignment: .bottom) {
                            // The underline takes no room, so opening a note moves nothing.
                            Rectangle()
                                .fill(Palette.tint)
                                .frame(height: Layout.noteUnderline)
                                .offset(y: Layout.noteUnderline)
                        }
                        .accessibilityIdentifier("note-field")
                }
                .frame(minHeight: Layout.noteLineHeight, alignment: .top)
                // One row for new and edited notes: the marks lead, Cancel and Save trail. All four share one size
                // and one baseline. The labels never wrap.
                HStack(alignment: .firstTextBaseline, spacing: gap) {
                    actions(current)
                }
                .typeStyle(Layout.noteText)
                .buttonStyle(.borderless)
                .linkStyle()
                if let error = model.notes.error {
                    Text(error)
                        .typeStyle(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
        }
    }

    @ViewBuilder private func actions(_ current: NoteDraft) -> some View {
        if canMark {
            Button("Start here") { draft?.start(at: elapsed()) }
                .fixedSize()
                .accessibilityIdentifier("start-note")
            Button("End here") { draft?.end(at: elapsed()) }
                .fixedSize()
                .accessibilityIdentifier("end-note")
        }
        Spacer(minLength: 0)
        Button("Cancel") { draft = nil }
            .fixedSize()
            .accessibilityIdentifier("cancel-note")
        Button("Save", action: commit)
            .fontWeight(Layout.noteSaveWeight.weight)
            .fixedSize()
            .accessibilityIdentifier("save-note")
    }

    private var text: Binding<String> {
        Binding(
            get: { draft?.text ?? "" },
            set: { new in
                guard draft?.typed(new) == true else { return }
                commit()
            })
    }

    /// A failed write keeps the draft, so the text is not lost.
    private func commit() {
        guard let current = draft, save(current) else { return }
        draft = nil
    }
}

/// The keyboard of the open note. It opens with the note, with no tap on the field, and the row of the note, its
/// buttons included, stays on top of it while the field grows. A focus that SwiftUI sets while the list row turns into
/// the form does not reach the field, and a SwiftUI scroll to the row ends behind the keyboard, so both use UIKit.
private struct NoteKeyboard: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        /// How often the field asks for the keyboard, and the pause between two asks. The pause also lets the row
        /// take its new height before it moves.
        private static let tries = 10
        private static let pause = Duration.milliseconds(100)
        private var asked = 0
        /// The top of the keyboard in window coordinates, while a keyboard shows.
        private var keyboardTop: CGFloat?
        private var height: CGFloat = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            NotificationCenter.default.removeObserver(self)
            guard window != nil else { return }
            // The keyboard grows after it shows, for its suggestion bar, so every change of its frame counts.
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardDidChangeFrameNotification,
                object: nil)
            asked = 0
            ask()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // The field grows with its lines.
            guard bounds.height != height else { return }
            height = bounds.height
            later { $0.reveal() }
        }

        @objc private func keyboardChanged(_ notification: Notification) {
            guard let window, let screen = window.windowScene?.screen,
                let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            else { return }
            let top = window.convert(frame, from: screen.coordinateSpace).minY
            keyboardTop = top < window.bounds.maxY ? top : nil
            reveal()
        }

        private func ask() {
            guard window != nil, asked < Self.tries else { return }
            asked += 1
            if let field = cell.flatMap(Self.field(in:)), field.isFirstResponder || field.becomeFirstResponder() {
                return
            }
            later { $0.ask() }
        }

        /// Moves the list by as much as the keyboard covers of the row, and no more.
        private func reveal() {
            guard let top = keyboardTop, let window, let cell, Self.field(in: cell)?.isFirstResponder == true,
                let list = Self.scrollView(above: cell)
            else { return }
            let covered = cell.convert(cell.bounds, to: window).maxY - top
            guard covered > 0 else { return }
            let end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
            let y = min(list.contentOffset.y + covered, end)
            guard y > list.contentOffset.y else { return }
            list.setContentOffset(CGPoint(x: list.contentOffset.x, y: y), animated: true)
        }

        private func later(_ step: @escaping @MainActor (Probe) -> Void) {
            Task { [weak self] in
                try? await Task.sleep(for: Self.pause)
                if let self { step(self) }
            }
        }

        /// The list row that holds the field.
        private var cell: UIView? {
            var up = superview
            while let view = up, !(view is UICollectionViewCell) { up = view.superview }
            return up
        }

        private static func scrollView(above view: UIView) -> UIScrollView? {
            var up = view.superview
            while let next = up, !(next is UIScrollView) { up = next.superview }
            return up as? UIScrollView
        }

        /// The one text input of the row.
        private static func field(in view: UIView) -> UIView? {
            if view is UITextField || view is UITextView { return view }
            return view.subviews.lazy.compactMap(field(in:)).first
        }
    }
}

/// The title of a movement row. A long title wraps into plain left-aligned lines and never ends in an ellipsis, also
/// while the row opens or starts to play.
///
/// The movement number stands in a column of its own before the name, so a long name wraps under the name. Only the
/// name makes room for the column. Everything else in the row keeps its full width.
private struct MovementTitle: View {
    let label: MovementLabel
    /// The widest movement number of the work. Nil when no row of the work has a number: then no column shows.
    let widestNumber: String?
    let style: TypeStyle
    /// The number and the name are one element, so VoiceOver reads them together and its focus covers both.
    let spoken: String

    var body: some View {
        if let widestNumber {
            HStack(alignment: .firstTextBaseline, spacing: Layout.movementNumberGap) {
                Text(verbatim: widestNumber)
                    .hidden()
                    .overlay(alignment: .trailingFirstTextBaseline) { Text(verbatim: label.number ?? "") }
                    .monospacedDigit()
                    // One weight for every row, so the column keeps its width when a movement starts to play.
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize()
                name
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isStaticText)
        } else {
            // A container around a single text shows that text twice in the accessibility tree.
            name.accessibilityLabel(spoken)
        }
    }

    private var name: some View {
        Text(label.name)
            .typeStyle(style)
            .ink()
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The number that takes the most room. "VIII" is wider than "XII", so the count of letters does not tell.
    static func widestNumber(of labels: some Sequence<MovementLabel>) -> String? {
        let font = UIFont.monospacedDigitSystemFont(ofSize: TypeStyle.body.size, weight: .regular)
        let widths = Set(labels.compactMap(\.number)).map { number in
            (number: number, width: (number as NSString).size(withAttributes: [.font: font]).width)
        }
        return widths.max { $0.width < $1.width }?.number
    }
}

/// A button that does not dim its label while a finger is down. A row that opens must not flash its duration.
struct StillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

extension ButtonStyle where Self == StillButtonStyle {
    static var still: StillButtonStyle { StillButtonStyle() }
}

/// How far the playing movement has played.
struct PlaybackProgress: View {
    let player: PlaybackSession
    /// The listening notes of the movement, as marks on the bar.
    var notes: [ListeningNote] = []
    /// The note being written: its range shows on the bar before Save.
    var draft: NoteDraft?
    var jump: (ListeningNote) -> Void = { _ in }
    @ScaledMetric(space: .xs) private var lineGap: CGFloat

    var body: some View {
        Group {
            if let progress = player.progress {
                PositionBar(
                    player: player, elapsed: progress.elapsed, duration: progress.duration, notes: notes, draft: draft,
                    jump: jump
                )
                .id(progress.movement)
                .padding(.vertical, lineGap)
            }
        }
        // A container keeps the identifiers of its children, such as the position bar.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("playback-progress")
    }

    static func times(_ elapsed: Double, of duration: Double) -> some View {
        HStack {
            Text(time(elapsed))
            Spacer()
            Text("−" + time(max(duration - elapsed, 0)))
        }
        .typeStyle(.caption1)
        .foregroundStyle(Palette.textSecondary)
    }

    /// The times, or the slow-connection line in their place (ADR 0060). Hidden copies of both messages reserve
    /// their wrapped height at every width and text size, so the controls never move when the line appears.
    static func under(_ elapsed: Double, of duration: Double, line: String?, offlineLine: String? = nil) -> some View {
        ZStack {
            Text(SlowConnectionLine.startText).hidden()
            Text(SlowConnectionLine.resumeText).hidden()
            if let offlineLine { Text(offlineLine).hidden() }
            times(elapsed, of: duration)
                .opacity(line == nil ? 1 : 0)
                .accessibilityHidden(line != nil)
            if let line {
                Text(line)
                    .typeStyle(.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityIdentifier("slow-connection")
            }
        }
        .typeStyle(.caption1)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    static func time(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded()).localizedTime(seconds >= 3600 ? .hourMinuteSecond : .minuteSecond)
    }
}

/// The position in the current movement: a bar with no handle, as specimen player.html `.mv-bar`. A drag moves
/// playback when the finger lifts, so the movement does not restart for every step of the drag.
private struct PositionBar: View {
    @Environment(AppModel.self) private var model
    let player: PlaybackSession
    let elapsed: Double
    let duration: Double
    /// The saved notes. The marks and the room come from `drawn`, which holds the draft too.
    let notes: [ListeningNote]
    let draft: NoteDraft?
    let jump: (ListeningNote) -> Void
    @State private var scrub = PositionScrub()
    @State private var width = 0.0
    @GestureState private var isTouching = false
    @ScaledMetric(space: .xs) private var lineGap: CGFloat

    var body: some View {
        let shown = min(scrub.shown(elapsed: elapsed), duration)
        VStack(alignment: .leading, spacing: lineGap) {
            bar(shown)
            PlaybackProgress.under(shown, of: duration, line: player.slowLine, offlineLine: model.offline.stopLine)
            if let quality = player.qualityLine {
                Text(quality)
                    .typeStyle(.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("audio-quality")
            }
        }
        .onChange(of: elapsed) { _, now in scrub.observe(elapsed: now) }
        // A cancelled drag never calls onEnded, and a new movement replaces this bar while a finger holds it.
        .onChange(of: isTouching) { _, touching in
            if !touching { stopScrubbing() }
        }
        .onDisappear { stopScrubbing() }
    }

    private func stopScrubbing() {
        scrub.cancel()
        if model.isScrubbing { model.isScrubbing = false }
    }

    private func bar(_ shown: Double) -> some View {
        let drawn = ListeningNotes.shown(notes, draft: draft)
        let lanes = ListeningNotes.lanes(drawn.notes, reach: reach)
        let room = ListeningNotes.room(drawn.notes, duration: duration, width: width)
        return ZStack(alignment: .leading) {
            Capsule().fill(Palette.fillStandard)
            Capsule().fill(Palette.tint)
                .frame(width: width * PositionScrub.share(shown, of: duration))
        }
        .frame(height: Layout.positionBar)
        .overlay(alignment: .topLeading) { marks(drawn.notes, draft: drawn.draft, lanes: lanes) }
        .onGeometryChange(for: Double.self) {
            Double($0.size.width)
        } action: {
            width = $0
        }
        // The touch area is the height of a system slider, plus the marks above it so that they stay tappable.
        // The layout keeps the thin bar and the room of the marks, so they never cover the text above.
        .padding(.vertical, -Layout.positionBarInset)
        .modifier(NoteRoom(notes: drawn.notes, duration: duration))
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($isTouching) { _, state, _ in state = true }
                .onChanged { value in
                    if !model.isScrubbing { model.isScrubbing = true }
                    scrub.drag(to: PositionScrub.seconds(at: value.location.x, width: width, duration: duration))
                }
                .onEnded { value in
                    model.isScrubbing = false
                    let top = room - Layout.positionBarInset
                    if let note = tapped(value, above: top, in: drawn), note.id != drawn.draft {
                        scrub.cancel()
                        jump(note)
                        return
                    }
                    scrub.drag(to: PositionScrub.seconds(at: value.location.x, width: width, duration: duration))
                    if let target = scrub.release() { player.seek(to: target) }
                }
        )
        .padding(.vertical, Layout.positionBarInset)
        .accessibilityRepresentation {
            Slider(
                value: Binding(get: { shown }, set: { player.seek(to: $0) }),
                in: 0...max(duration, 1))
        }
        .accessibilityLabel("Position")
        .accessibilityValue(PlaybackProgress.time(shown))
        .accessibilityIdentifier("position")
    }
}

extension PositionBar {
    /// A note mark is this many seconds wide on the bar.
    private var reach: Double { ListeningNotes.reach(width: width, duration: duration) }

    /// Dots for moments and lines for spans above the bar. Notes that overlap stack in lanes.
    /// The mark of the note being written is a thin outline of the same size and place, as specimen `.draft`.
    private func marks(_ notes: [ListeningNote], draft: UUID?, lanes: [UUID: Int]) -> some View {
        let pitch = -Layout.noteDotTop
        return ZStack(alignment: .topLeading) {
            ForEach(notes) { note in
                let outline = note.id == draft
                let lift = pitch * CGFloat(lanes[note.id] ?? 0)
                let from = CGFloat(width * PositionScrub.share(note.at, of: duration))
                if let end = note.end {
                    let to = CGFloat(width * PositionScrub.share(end, of: duration))
                    mark(Capsule(), outline: outline)
                        .frame(width: ListeningNotes.spanWidth(from: from, to: to), height: Layout.noteSpan)
                        .position(x: (from + to) / 2, y: Layout.noteSpanTop + Layout.noteSpan / 2 - lift)
                } else {
                    mark(Circle(), outline: outline)
                        .frame(width: Layout.noteDot, height: Layout.noteDot)
                        .position(x: from, y: Layout.noteDotTop + Layout.noteDot / 2 - lift)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A saved mark is filled; the mark of the note being written is a thin outline in the tint.
    @ViewBuilder private func mark(_ shape: some InsettableShape, outline: Bool) -> some View {
        if outline {
            shape.strokeBorder(Palette.tint, lineWidth: Layout.noteDraftLine)
        } else {
            shape.fill(Palette.textSecondary)
        }
    }

    /// The note of a tap above the bar, where the marks are. A tap or a drag on the bar itself scrubs.
    /// `top` is the distance from the top of the touch area to the top of the bar.
    private func tapped(
        _ value: DragGesture.Value, above top: CGFloat, in drawn: (notes: [ListeningNote], draft: UUID?)
    ) -> ListeningNote? {
        let still = max(abs(value.translation.width), abs(value.translation.height)) <= Layout.noteDot
        guard still, value.startLocation.y < top else { return nil }
        return ListeningNotes.note(
            atX: value.startLocation.x, rise: top - value.startLocation.y, in: drawn.notes, width: width,
            duration: duration)
    }
}

/// Room above the playback bar for its note lanes. The room comes from the width that the layout proposes, so the
/// row has its final height in the first pass and does not grow when the bar learns its width.
struct NoteRoom: ViewModifier {
    let notes: [ListeningNote]
    let duration: Double

    func body(content: Content) -> some View {
        Room(notes: notes, duration: duration) { content }
    }

    private struct Room: SwiftUI.Layout {
        let notes: [ListeningNote]
        let duration: Double

        func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
            guard let bar = subviews.first else { return .zero }
            let size = bar.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            let room = ListeningNotes.room(notes, duration: duration, width: size.width)
            return CGSize(width: size.width, height: size.height + room)
        }

        func placeSubviews(
            in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()
        ) {
            subviews.first?.place(
                at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading,
                proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

/// Proposes a share of the offered width to its one subview and centres it (specimen `width: 60%`).
private struct ShareOfWidth: ViewModifier {
    let share: CGFloat

    func body(content: Content) -> some View {
        Share(share: share) { content }
    }

    private struct Share: SwiftUI.Layout {
        let share: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
            guard let view = subviews.first else { return .zero }
            let width = proposal.width.map { $0 * share }
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            return CGSize(width: proposal.width ?? size.width, height: size.height)
        }

        func placeSubviews(
            in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()
        ) {
            subviews.first?.place(
                at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top,
                proposal: ProposedViewSize(width: bounds.width * share, height: nil))
        }
    }
}

/// The row of the next queue item at the end of the player. It shows the cover, title and album.
/// A tap on the row skips to the item at once; the row itself only shows what comes.
private struct NextItemRow: View {
    let item: QueueItem

    var body: some View {
        HStack(spacing: Space.m.points) {
            CoverImage(song: item.recording.songs.first, points: Measure.coverRow)
                .frame(width: Measure.coverRow, height: Measure.coverRow)
                .clipShape(.rect(cornerRadius: Radius.s))
            VStack(alignment: .leading, spacing: Space.inGroup.points) {
                Text(item.work.title)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                if !item.recording.album.isEmpty {
                    Text(item.recording.album)
                        .typeStyle(.subheadline)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: Measure.hitTarget)
        .keepsEveryLine()
        .accessibilityElement(children: .combine)
    }
}

/// The disabled Play control names its cause, as work.html and player.html require.
private struct OfflinePlaybackReason: View {
    var style = Layout.offlineReason

    var body: some View {
        Text("Not on this iPhone")
            .typeStyle(style)
            .foregroundStyle(Palette.textSecondary)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("offline-why")
    }
}

/// A capsule button face: filled in the accent, or muted on the quiet fill.
struct CapsuleLabel: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let systemImage: String?
    let filled: Bool

    var body: some View {
        HStack(spacing: Layout.capsuleGap) {
            if let systemImage {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
            }
            Text(LocalizedStringKey(title))
                .fixedSize(horizontal: false, vertical: true)
        }
        .typeStyle(Layout.capsuleLabel)
        .multilineTextAlignment(.center)
        .foregroundStyle(isEnabled ? (filled ? Palette.onAccent : Palette.tint) : Palette.textTertiary)
        .padding(.horizontal, Layout.capsuleInset)
        .frame(maxWidth: .infinity, minHeight: Layout.capsuleHeight)
        .background(filled && isEnabled ? Palette.accentFill : Palette.fillQuiet, in: .capsule)
        .contentShape(.capsule)
    }
}
