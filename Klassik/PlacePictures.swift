import Foundation
import UIKit

/// A picture of each place, taken when the listener left it. A Back swipe shows it under the sliding page, because
/// showing the place itself blocks the main thread and the page then loses the finger.
@MainActor
struct PlacePictures {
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

    /// What one page shows. A picture must never show content that the listener changed or deleted, but a change that
    /// its page does not show must not refuse it.
    struct Content: Equatable {
        private let indexVersion: Int
        /// A star change does not rebuild the index. Empty on a page that draws no favourites.
        private var starredSongs: Set<String> = []
        /// The listener data that the page draws. Every other field keeps its default.
        private var listener = DeviceStore.Data()

        /// `page` is the top of the stack of `place`, or nil at its root.
        init(
            of place: Place, page: Page?, indexVersion: Int, starredSongs: Set<String>, listener data: DeviceStore.Data
        ) {
            self.indexVersion = indexVersion
            var drawsFavourites = true
            switch page {
            case nil:
                switch place {
                case .library: listener.library = data.library
                case .chronology: break
                case .search: listener.recentSearches = data.recentSearches
                }
            case .recording, .album:
                listener.notes = data.notes
            case .composers, .performers, .favourites, .genres, .roles, .results, .composer, .work, .performer,
                .albums, .recordings, .worksToConfirm, .worksWithoutMatch, .albumsToTag:
                break
            case .settings, .diagnostics, .serverConnection:
                drawsFavourites = false
                listener.pendingFavourites = data.pendingFavourites
            case .connect, .rawTags, .sources, .dataEnrichment, .classicalFilter, .localStorage, .swipeActions,
                .licences, .licence, .taggingGuide:
                drawsFavourites = false
            }
            guard drawsFavourites else { return }
            self.starredSongs = starredSongs
            listener.favouriteWorks = data.favouriteWorks
            listener.favouriteAlbums = data.favouriteAlbums
            listener.favouriteArtists = data.favouriteArtists
        }
    }

    private var pictures: [Place: (view: UIView, look: Look, content: Content)] = [:]

    /// Takes the picture from the last drawn frame of `page`, so the page must still be on screen.
    mutating func take(of page: UIView, place: Place, look: Look, content: Content) {
        pictures[place] = page.snapshotView(afterScreenUpdates: false).map { ($0, look, content) }
    }

    func picture(of place: Place, look: Look, content: Content) -> UIView? {
        guard let picture = pictures[place], picture.look == look, picture.content == content else { return nil }
        return picture.view
    }

    mutating func removeAll() {
        pictures = [:]
    }
}
