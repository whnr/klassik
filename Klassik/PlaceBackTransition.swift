import SwiftUI
import UIKit

/// Slides the page of a place away on a cross-tab Back. The tab changes only when the finger lifts: a tab change
/// blocks the main thread, and the page would lose the finger. So a cancelled drag has nothing to restore.
@MainActor
final class PlaceBackTransition {
    weak var surface: UIView?
    private(set) var isRunning = false
    /// A finger drives the page. The settling animation after it lifts does not count.
    private(set) var isTracking = false
    private var overlay: UIView?
    private var snapshot: UIView?
    /// The picture of the previous place under the page of a drag. The arrow has none: its tab changes at once.
    private var previous: UIView?
    /// Changes the tab at the end of a drag.
    private var goBack: (() -> Void)?
    private var distance: CGFloat = 0
    private var width: CGFloat = 0
    /// Counts the slides. The end of a slide that a newer one replaced must not remove the page of the newer one.
    private var slide = 0
    private var completes = false
    var onCompletion: (() -> Void)?
    private let probe = BackSlideProbe.make()

    /// `showPrevious` puts a picture of the previous place under the page and returns it. The transition removes it.
    func beginDrag(pageWidth: CGFloat, bottom: CGFloat, showPrevious: () -> UIView, goBack: @escaping () -> Void) {
        let removed = endSettling()
        guard !isRunning else { return }
        self.goBack = goBack
        if begin(bottom: bottom, fresh: removed) {
            previous = showPrevious()
            return
        }
        // Without a window or a snapshot no page slides. The drag still goes back when it completes.
        width = pageWidth
        distance = 0
        isRunning = true
        isTracking = true
        probe?.began(width: width)
    }

    /// UIKit can merge the moves of a drag on a busy main thread, so only the end surely has the whole distance.
    func endDrag(distance: CGFloat, velocity: CGFloat, cancelled: Bool, reduceMotion: Bool) {
        update(distance: distance)
        finish(velocity: velocity, cancelled: cancelled, reduceMotion: reduceMotion)
    }

    /// The last frame still shows a page that left in this turn, and a strip of it would travel with the new page.
    /// `fresh` renders the window again before the snapshot. Without such a page the last frame is right.
    private func begin(bottom: CGFloat, fresh: Bool) -> Bool {
        guard !isRunning, let window = surface?.window else { return false }
        var rect = window.bounds.inset(by: window.safeAreaInsets).insetBy(dx: Measure.timeline, dy: 0)
        rect.size.height = max(0, window.bounds.maxY - bottom - rect.minY)
        guard let snapshot = window.resizableSnapshotView(from: rect, afterScreenUpdates: fresh, withCapInsets: .zero)
        else { return false }
        let overlay = UIView(frame: rect)
        overlay.clipsToBounds = true
        overlay.accessibilityElementsHidden = true
        // The window pan drives the drag. A touch during the settling animation must reach the page below.
        overlay.isUserInteractionEnabled = false
        snapshot.frame = overlay.bounds
        overlay.addSubview(snapshot)
        window.addSubview(overlay)
        self.overlay = overlay
        self.snapshot = snapshot
        width = rect.width
        distance = 0
        isRunning = true
        isTracking = true
        probe?.began(width: width)
        return true
    }

    func update(distance: CGFloat) {
        guard isTracking else { return }
        self.distance = min(width, max(0, distance))
        guard let snapshot else { return }
        snapshot.transform = CGAffineTransform(translationX: self.distance, y: 0)
        probe?.dragged(to: self.distance)
    }

    private func finish(velocity: CGFloat, cancelled: Bool, reduceMotion: Bool) {
        guard isTracking else { return }
        isTracking = false
        completes = !cancelled && distance + velocity * 0.2 > width / 2
        let goBack = completes ? self.goBack : nil
        self.goBack = nil
        guard let snapshot else {
            goBack?()
            end(slide)
            return
        }
        probe?.settling(snapshot)
        let fades = reduceMotion && completes
        let rest = completes ? width : 0
        let slide = self.slide
        Motion.glide.animate(
            from: snapshot.transform.tx, to: rest, speed: velocity, reduceMotion: reduceMotion
        ) {
            if fades { snapshot.alpha = 0 } else { snapshot.transform = CGAffineTransform(translationX: rest, y: 0) }
        } completion: {
            // SwiftUI must show the new tab before the picture leaves the window.
            DispatchQueue.main.async { self.end(slide) }
        }
        if let goBack {
            // The render server must have the animation before the tab change blocks the main thread.
            CATransaction.flush()
            withoutAnimation(goBack)
        }
    }

    /// A spring comes to rest slowly. A new Back does not wait for the last points of the one before.
    /// True when it removed the page of that Back.
    private func endSettling() -> Bool {
        guard isRunning, !isTracking else { return false }
        end(slide)
        return true
    }

    private func end(_ ended: Int) {
        guard ended == slide, isRunning else { return }
        slide += 1
        probe?.ended(completes: completes, in: overlay?.window ?? surface?.window)
        overlay?.removeFromSuperview()
        overlay = nil
        snapshot = nil
        previous?.removeFromSuperview()
        previous = nil
        isRunning = false
        onCompletion?()
    }

    func perform(reduceMotion: Bool, bottom: CGFloat, action: () -> Void) {
        let removed = endSettling()
        if begin(bottom: bottom, fresh: removed) {
            withoutAnimation(action)
            // The arrow has no finger: the page starts in place and slides the whole width.
            distance = width
            finish(velocity: 0, cancelled: false, reduceMotion: reduceMotion)
        } else if !isRunning {
            // Without a window or a snapshot the arrow must still go back, though the page cannot slide.
            action()
            probe?.replaced(in: surface?.window)
        }
    }

    private func withoutAnimation(_ action: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, action)
    }
}

/// The window supplies the rendered page, including its scroll position, without rebuilding its SwiftUI stack.
struct PlaceBackSurface: UIViewRepresentable {
    let transition: PlaceBackTransition

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        transition.surface = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
