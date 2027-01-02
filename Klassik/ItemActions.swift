import SwiftUI

/// What a long press on one recording, album or work offers: Play, then the page menu of the item, then the
/// favourite.
struct ItemMenu {
    let item: QueueItem
    /// Only recordings and albums download, never a whole work.
    var downloads = false
    /// Nil when the server cannot star the item: the menu then offers no favourite.
    var favourite: FavouriteTarget?

    /// Only recordings and albums download and show tags; a work row queues its top recording.
    var kind: PageMenu.Kind {
        guard downloads else { return .work }
        return item.recording.isAlbum ? .album : .recording
    }

    @MainActor func actionItem(_ model: AppModel) -> QueueItem {
        guard kind == .work, model.immediateOffline.isOffline,
            let recording = model.recordingOrder.reference(of: item.work, onThisIPhone: model.onThisIPhone)
        else { return item }
        return QueueItem(work: item.work, recording: recording)
    }

    /// The menu of a work. Its queue actions take the reference recording.
    @MainActor static func work(_ work: WorkIndex.Work?, order: RecordingOrder) -> ItemMenu? {
        work.flatMap { work in
            order.reference(of: work).map {
                ItemMenu(item: QueueItem(work: work, recording: $0), favourite: .work(work.id))
            }
        }
    }

    static func album(_ album: WorkIndex.Album) -> ItemMenu {
        ItemMenu(item: album.item, downloads: true, favourite: album.recording.albumTarget)
    }

    @MainActor static func recording(
        _ recording: WorkIndex.Recording, of work: WorkIndex.Work, order: RecordingOrder
    ) -> ItemMenu {
        ItemMenu(
            item: QueueItem(work: work, recording: recording), downloads: true,
            favourite: order.target(of: recording, in: work))
    }
}

/// The items of an item's long-press menu.
struct ItemMenuItems: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let menu: ItemMenu

    var body: some View {
        let item = menu.actionItem(model)
        let target = PageMenuTarget(kind: menu.kind, item: item, album: album)
        let player = model.playback
        let isPlaying = player.recording?.id == item.recording.id
        let play = PageMenu.play(isPlaying: isPlaying, isPaused: player.isPaused)
        PageMenuItems(menu: target.menu(model, play: play)) {
            target.run($0, model: model, navigator: navigator)
        }
        // Rows have no fermata of their own to tap, so the favourite stays in their menu.
        if let favourite = menu.favourite { Section { ItemFavouriteButton(target: favourite) } }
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
    let target: FavouriteTarget

    var body: some View {
        let order = model.recordingOrder
        let isSet = order.isFavourite(target)
        return Button {
            order.toggleAtOnce(target)
        } label: {
            Label {
                Text(FavouriteAction.title(isSet: isSet))
            } icon: {
                Image(uiImage: FermataShape.icon)
            }
        }
        .accessibilityIdentifier("favourite-action")
        .accessibilityValue(isSet ? "Favourite" : "Not a favourite")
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

    private var item: QueueItem { menu.actionItem(model) }
    private var cannotStartQueue: Bool {
        model.cannotStartQueue(with: item.recording)
    }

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
                .disabled(cannotStartQueue)
                .accessibilityHint(cannotStartQueue ? RowDimming.spoken : "")
        case .addToQueue:
            Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { addToQueue() }
                .tint(Palette.swipeAddToQueue.color)
                .disabled(cannotStartQueue)
                .accessibilityHint(cannotStartQueue ? RowDimming.spoken : "")
        case .download:
            if menu.downloads { downloadButton.tint(Palette.swipeDownload.color) }
        case .favourite:
            if let favourite = menu.favourite {
                ItemFavouriteButton(target: favourite).tint(Palette.swipeFavourite.color)
            }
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
