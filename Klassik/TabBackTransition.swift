import UIKit

/// The place where a cross-tab Back slides.
@MainActor
protocol TabBackStage: AnyObject {
    /// The whole page of the tab that shows, without the bars. Nil while no tab is on screen.
    var backPage: UIView? { get }
    func pagePicture(afterUpdates: Bool) -> UIView?
    func barPicture() -> UIView?
    /// Puts a view over that page and below the player and the bars.
    func cover(with view: UIView)
    /// Shows the tab that the navigator selects now. The page of that tab can then move in this turn.
    func showSelectedTab()
    /// The corner radius of the display. The page that moves has the same corners.
    var screenCorner: CGFloat { get }
}

extension TabBackStage {
    func pagePicture(afterUpdates: Bool) -> UIView? {
        guard let page = backPage, page.window != nil else { return nil }
        return page.snapshotView(afterScreenUpdates: afterUpdates)
    }

    func barPicture() -> UIView? { nil }
}

/// Slides the page of a tab away on a cross-tab Back. The tab changes only when the finger lifts: a tab change
/// blocks the main thread, and the page would lose the finger. Only a page without a true picture changes it before.
@MainActor
final class TabBackTransition {
    weak var stage: (any TabBackStage)?
    private(set) var isRunning = false
    /// A finger drives the page. The settling animation after it lifts does not count.
    private(set) var isTracking = false
    private var view: BackSlideView?
    /// Changes the tab at the end of a drag.
    private var goBack: (() -> Void)?
    private var reduceMotion = false
    private var distance: CGFloat = 0
    private var width: CGFloat = 0
    /// Counts the slides. The end of a slide that a newer one replaced must not remove the page of the newer one.
    private var slide = 0
    private var completes = false
    var onCompletion: (() -> Void)?
    private let probe = BackSlideProbe.make()

    /// `previous` gives a picture of the previous tab, which shows under the page. The transition removes it. Without
    /// a picture it puts the tab itself on the stage and gives nil.
    func beginDrag(pageWidth: CGFloat, reduceMotion: Bool, previous: () -> UIView?, goBack: @escaping () -> Void) {
        endSettling()
        guard !isRunning else { return }
        self.goBack = goBack
        if let snapshot = pageSnapshot() {
            let returning = reduceMotion ? pageSnapshot() : nil
            let bar = stage?.barPicture()
            let picture = previous()
            let view = BackSlideView(
                leaving: snapshot, returning: returning, previous: picture, corner: stage?.screenCorner ?? 0,
                reduceMotion: reduceMotion)
            if let bar { view.addSubview(bar) }
            if picture == nil {
                view.reveal(stage?.backPage)
                view.focusBelow(false)
            }
            start(view, reduceMotion)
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
    func endDrag(distance: CGFloat, velocity: CGFloat, cancelled: Bool) {
        update(distance: distance)
        finish(completes: !cancelled && self.distance + velocity * 0.2 > width / 2, velocity: velocity)
    }

    /// The last drawn frame of the page alone: a page that a Back before this one still moves is no part of it.
    private func pageSnapshot() -> UIView? {
        stage?.pagePicture(afterUpdates: false)
    }

    private func start(_ view: BackSlideView, _ reduceMotion: Bool) {
        stage?.cover(with: view)
        self.view = view
        self.reduceMotion = reduceMotion
        width = view.bounds.width
        distance = 0
        isRunning = true
        isTracking = true
        probe?.began(width: width)
    }

    func update(distance: CGFloat) {
        guard isTracking else { return }
        self.distance = min(width, max(0, distance))
        guard let view else { return }
        view.show(at: self.distance)
        probe?.dragged(to: self.distance)
    }

    private func finish(completes: Bool, velocity: CGFloat) {
        guard isTracking else { return }
        isTracking = false
        self.completes = completes
        let goBack = completes ? self.goBack : nil
        self.goBack = nil
        guard let view else {
            goBack?()
            end(slide)
            return
        }
        probe?.settling(view.page)
        view.focusBelow(completes)
        let fades = reduceMotion
        let rest = completes ? width : 0
        let slide = self.slide
        Motion.glide.animate(
            from: view.page.transform.tx, to: rest, speed: velocity, reduceMotion: reduceMotion
        ) {
            if fades { view.fade(completes: completes) } else { view.show(at: rest) }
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
    private func endSettling() {
        if isRunning, !isTracking { end(slide) }
    }

    private func end(_ ended: Int) {
        guard ended == slide, isRunning else { return }
        slide += 1
        probe?.ended(completes: completes, in: view?.window ?? stage?.backPage?.window)
        // A cancelled Back over the tab itself has to give the stage back to the page that leaves.
        stage?.showSelectedTab()
        view?.remove()
        view = nil
        isRunning = false
        onCompletion?()
    }

    /// The arrow changes the tab at once, so its page slides off the live page of the previous tab.
    func perform(reduceMotion: Bool, action: () -> Void) {
        endSettling()
        guard !isRunning else { return }
        guard let snapshot = pageSnapshot() else {
            // Without a window or a snapshot the arrow must still go back, though the page cannot slide.
            action()
            probe?.replaced(in: stage?.backPage?.window)
            return
        }
        let bar = stage?.barPicture()
        withoutAnimation(action)
        stage?.showSelectedTab()
        let picture = stage?.pagePicture(afterUpdates: true)
        let view = BackSlideView(
            leaving: snapshot, previous: picture, corner: stage?.screenCorner ?? 0, reduceMotion: reduceMotion)
        if let bar { view.addSubview(bar) }
        if picture == nil { view.reveal(stage?.backPage) }
        start(view, reduceMotion)
        if reduceMotion { view.clearShade() }
        // The animation starts from the last committed place, so the page below must stand at its start by then.
        CATransaction.flush()
        finish(completes: true, velocity: 0)
    }
}
