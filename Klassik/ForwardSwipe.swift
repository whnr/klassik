import UIKit

/// The end of a drag from the right screen edge. Past half the width, or with a fling, it goes forward.
struct ForwardSwipeLift {
    let distance: CGFloat
    let velocity: CGFloat
    let width: CGFloat

    /// A fling counts for the way that it would go in a quarter second.
    var goesForward: Bool { distance + velocity / 4 > width / 2 }
}

/// A drag from the right screen edge does what the forward button does, when the finger lifts. UIKit has no
/// interactive push, so no page follows the finger, and the system plays its own push.
@MainActor
final class ForwardSwipe: NSObject, UIGestureRecognizerDelegate {
    /// The page view that takes the drag, and the page that a drag would open. Nil while no drag may start.
    private let target: () -> (view: UIView, page: Page)?
    private let open: (Page) -> Void
    /// The page that the forward button named when the drag began.
    private var page: Page?

    init(target: @escaping () -> (view: UIView, page: Page)?, open: @escaping (Page) -> Void) {
        self.target = target
        self.open = open
    }

    func install(in view: UIView) {
        let pan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.edges = .right
        pan.delegate = self
        view.addGestureRecognizer(pan)
    }

    /// The tab bar and the open player lie outside the page view, so they keep their touches.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view = target()?.view else { return false }
        return touch.view?.isDescendant(of: view) == true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: pan.view)
        return -velocity.x > abs(velocity.y)
    }

    /// The rows wait for this edge, as they do for the system swipe back. The system swipe back never waits.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        !(other is UIScreenEdgePanGestureRecognizer)
    }

    @objc private func drag(_ pan: UIScreenEdgePanGestureRecognizer) {
        switch pan.state {
        case .began:
            page = target()?.page
        case .ended:
            let lift = ForwardSwipeLift(
                distance: -pan.translation(in: pan.view).x, velocity: -pan.velocity(in: pan.view).x,
                width: pan.view?.bounds.width ?? 0)
            // Another finger can change the page or the tab during the drag.
            if let page, lift.goesForward, target()?.page == page { open(page) }
            page = nil
        case .cancelled, .failed:
            page = nil
        default: break
        }
    }
}
