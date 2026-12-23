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
    }

    private var pictures: [Place: (view: UIView, look: Look)] = [:]

    /// Takes the picture from the last drawn frame of `page`, so the page must still be on screen.
    mutating func take(of page: UIView, place: Place, look: Look) {
        pictures[place] = page.snapshotView(afterScreenUpdates: false).map { ($0, look) }
    }

    func picture(of place: Place, look: Look) -> UIView? {
        guard let picture = pictures[place], picture.look == look else { return nil }
        return picture.view
    }
}
