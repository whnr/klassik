import Foundation
import UIKit

/// A picture of each tab, taken when the listener left it. A Back swipe shows it under the sliding page, because
/// showing the tab itself blocks the main thread and the page then loses the finger.
@MainActor
struct TabPictures {
    /// What changes the drawing of every page. A picture with another look than the app has now is of no use.
    struct Look: Equatable {
        let style: UIUserInterfaceStyle
        let contrast: UIAccessibilityContrast
        let textSize: UIContentSizeCategory
        let side: TimelineSide
        let accent: AccentFamily
        /// The page content moves sideways when the timeline shows.
        let showsTimeline: Bool
        let boldText: Bool
    }

    /// What the app shows now, beside the library and the data of the listener.
    struct Now: Equatable {
        /// The item and the movement that a page marks as playing.
        var item: UUID?
        var movement: Int?
        var playingWork: String?
        var chronology: Chronology.Position?
        var status: StatusLineContent?
        var offline = OfflineState.online
        /// Rows dim by it, but only offline.
        var onThisIPhone = OnThisIPhone.nothing
    }

    /// What one page shows. A picture must never show content that the listener changed or deleted, but a change that
    /// its page does not show must not refuse it.
    struct Content: Equatable {
        private let page: Page?
        private let indexVersion: Int
        /// A star change does not rebuild the index. Empty on a page that draws no favourites.
        private var starredSongs: Set<String> = []
        /// The listener data that the page draws. Every other field keeps its default.
        private var listener = DeviceStore.Data()
        /// The part of the present state that the page draws. Every other field keeps its default.
        private var now = Now()

        /// `page` is the top of the stack of `tab`, or nil at its root.
        init(
            of tab: AppTab, page: Page?, indexVersion: Int, starredSongs: Set<String>, listener data: DeviceStore.Data,
            now state: Now
        ) {
            self.page = page
            self.indexVersion = indexVersion
            var drawsFavourites = true
            switch page {
            case nil:
                switch tab {
                case .library:
                    listener.library = data.library
                    now.status = state.status
                case .chronology:
                    now.status = state.status
                    now.playingWork = state.playingWork
                    now.chronology = state.chronology
                case .search: listener.recentSearches = data.recentSearches
                }
            case .recording, .album:
                listener.notes = data.notes
                now.item = state.item
                now.movement = state.movement
            case .work:
                now.item = state.item
            case .composers, .performers, .favourites, .genres, .roles, .results, .composer, .performer, .albums,
                .recordings, .worksToConfirm, .worksWithoutMatch, .albumsToTag:
                break
            case .settings, .diagnostics, .serverConnection:
                drawsFavourites = false
                listener.pendingFavourites = data.pendingFavourites
            case .connect, .rawTags, .sources, .dataEnrichment, .classicalFilter, .localStorage, .swipeActions,
                .licences, .licence, .taggingGuide:
                drawsFavourites = false
            }
            guard drawsFavourites else { return }
            now.offline = state.offline
            if state.offline.isOffline { now.onThisIPhone = state.onThisIPhone }
            self.starredSongs = starredSongs
            listener.favouriteWorks = data.favouriteWorks
            listener.favouriteAlbums = data.favouriteAlbums
            listener.favouriteArtists = data.favouriteArtists
        }
    }

    private var pictures: [AppTab: (view: UIView, look: Look, content: Content)] = [:]

    /// Takes the picture from the last drawn frame of `page`, so the page must still be on screen.
    mutating func take(of page: UIView, tab: AppTab, look: Look, content: Content) {
        keep(page.snapshotView(afterScreenUpdates: false), tab: tab, look: look, content: content)
    }

    mutating func keep(_ picture: UIView?, tab: AppTab, look: Look, content: Content) {
        pictures[tab] = picture.map { ($0, look, content) }
    }

    func picture(of tab: AppTab, look: Look, content: Content) -> UIView? {
        guard let picture = pictures[tab], picture.look == look, picture.content == content else { return nil }
        return picture.view
    }

    mutating func removeAll() {
        pictures = [:]
    }
}
