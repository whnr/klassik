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
    /// The page view that takes the drag, and the step that a drag would take. Nil while no drag may start.
    private let target: () -> (view: UIView, step: AppNavigator.ForwardStep)?
    private let open: (AppNavigator.ForwardStep) -> Void
    /// The step that the finger found when it touched the edge. The drag stays bound to it.
    private var step: AppNavigator.ForwardStep?

    init(
        target: @escaping () -> (view: UIView, step: AppNavigator.ForwardStep)?,
        open: @escaping (AppNavigator.ForwardStep) -> Void
    ) {
        self.target = target
        self.open = open
    }

    func install(in view: UIView) {
        let pan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.edges = .right
        pan.delegate = self
        view.addGestureRecognizer(pan)
    }

    /// The tab bar and the open player lie outside the page view, so they keep their touches. In a right-to-left
    /// interface this edge belongs to the system swipe back.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // A second finger must not bind the drag to another visit.
        guard gestureRecognizer.numberOfTouches == 0, let found = target(),
            found.view.effectiveUserInterfaceLayoutDirection == .leftToRight,
            touch.view?.isDescendant(of: found.view) == true
        else { return false }
        step = found.step
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, let step, target()?.step == step
        else { return false }
        let velocity = pan.velocity(in: pan.view)
        return -velocity.x > abs(velocity.y)
    }

    /// The row actions and the cover strips wait for this edge. Vertical scrolling and the system swipe back never wait.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        // A list holds the pan of its row actions beside the pan that scrolls it.
        guard other is UIPanGestureRecognizer, let scroll = other.view as? UIScrollView else { return false }
        return other !== scroll.panGestureRecognizer || scroll.contentSize.width > scroll.bounds.width
    }

    @objc private func drag(_ pan: UIScreenEdgePanGestureRecognizer) {
        guard pan.state == .ended, let step, target()?.step == step else { return }
        let lift = ForwardSwipeLift(
            distance: -pan.translation(in: pan.view).x, velocity: -pan.velocity(in: pan.view).x,
            width: pan.view?.bounds.width ?? 0)
        if lift.goesForward { open(step) }
    }
}
