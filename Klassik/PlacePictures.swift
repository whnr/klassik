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

    /// What the pages show. A picture must never show content that the listener changed or deleted.
    struct Content: Equatable {
        let indexVersion: Int
        /// A star change does not rebuild the index.
        let starredSongs: Set<String>
        let listenerRevision: UUID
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
