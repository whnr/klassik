import UIKit

/// The way back from one tab to the tab before it: the edge gesture, and the pages that the slide shows.
@MainActor
final class TabBackGesture: NSObject, UIGestureRecognizerDelegate, TabBackStage {
    var model: AppModel?
    var navigator: AppNavigator?
    var transition: TabBackTransition?
    var side = TimelineSide.right
    var screenCorner: CGFloat = 0
    /// The slide stays below the player. A finger that caught the player must not also go back.
    weak var playerSheet: PlayerSheet?
    private weak var controller: UITabBarController?
    private var edgePan: UIScreenEdgePanGestureRecognizer?
    private weak var nativePan: UIGestureRecognizer?
    private weak var nativePanView: UIView?
    private var pictures = TabPictures()
    /// The tab of the page that a finger moves, while the controller already shows the tab below it.
    private var leaving: AppTab?
    private weak var dragResponder: UIView?
    private var dragTab: AppTab?

    init(in controller: UITabBarController) {
        self.controller = controller
        super.init()
    }

    // MARK: Gesture

    /// The timeline is outside the navigation view. The window lets UIKit receive an edge touch through it.
    func configure() {
        guard transition?.isTracking != true, let navigator, let window = controller?.view.window else { return }
        if nativePan?.state == .began || nativePan?.state == .changed { return }
        if edgePan == nil {
            let pan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(drag(_:)))
            pan.edges = .left
            pan.delegate = self
            window.addGestureRecognizer(pan)
            edgePan = pan
        }
        let root = navigator.pages(in: navigator.selection).isEmpty
        edgePan?.isEnabled = root && !navigator.isPlayerOpen && navigator.backTarget(for: navigator.selection) != nil
        let navigation = navigationController(in: controller?.selectedViewController)
        let next =
            !root && side == .left && !navigator.isPlayerOpen
            ? navigation?.interactivePopGestureRecognizer : nil
        if nativePan !== next {
            if let nativePan, let nativePanView, nativePan.view !== nativePanView {
                nativePanView.addGestureRecognizer(nativePan)
            }
            nativePan = next
            nativePanView = next?.view
            if let next { window.addGestureRecognizer(next) }
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIScreenEdgePanGestureRecognizer,
            transition?.isTracking != true, let navigator,
            navigator.pages(in: navigator.selection).isEmpty,
            !navigator.isPlayerOpen, navigator.backTarget(for: navigator.selection) != nil
        else { return false }
        let velocity = pan.velocity(in: controller?.view)
        return velocity.x > abs(velocity.y)
    }

    /// The timeline keeps taps and vertical scrubs; its horizontal drag must not block a cross-tab Back gesture.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        // Row taps must fail when Back begins; only the timeline's continuous drag can run beside it.
        other !== playerSheet?.pan && (gestureRecognizer === edgePan || other === edgePan)
            && other is UIPanGestureRecognizer
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === edgePan && other !== playerSheet?.pan
    }

    private func navigationController(in controller: UIViewController?) -> UINavigationController? {
        if let navigation = controller as? UINavigationController { return navigation }
        for child in controller?.children ?? [] {
            if let navigation = navigationController(in: child) { return navigation }
        }
        return nil
    }

    @objc private func drag(_ pan: UIScreenEdgePanGestureRecognizer) {
        guard let navigator, let transition, let view = controller?.view else { return }
        switch pan.state {
        case .began:
            let tab = navigator.selection
            guard let target = navigator.backTarget(for: tab) else { return }
            let responder = firstResponder(in: backPage)
            transition.beginDrag(
                pageWidth: view.bounds.width, reduceMotion: UIAccessibility.isReduceMotionEnabled,
                previous: { pictureOrPage(of: target.tab, below: tab) },
                goBack: { navigator.goBack(from: tab) })
            dragResponder = responder
            dragTab = tab
            transition.update(distance: pan.translation(in: view).x)
        case .changed:
            transition.update(distance: pan.translation(in: view).x)
        case .ended, .cancelled, .failed:
            transition.endDrag(
                distance: pan.translation(in: view).x, velocity: pan.velocity(in: view).x,
                cancelled: pan.state != .ended)
            // The next Back swipe may start while the page settles, so the gestures follow the new tab now.
            view.setNeedsLayout()
        default: break
        }
    }

    // MARK: Pages

    /// Shows the tab that the navigator selects. An update during a drag repeats the tab that leaves, and it must
    /// not take the page below from the finger.
    func follow(_ tab: AppTab) {
        guard tab != leaving else { return }
        leaving = nil
        show(tab)
    }

    private func show(_ tab: AppTab) {
        let index = AppTab.allCases.firstIndex(of: tab) ?? 0
        guard let controller, controller.selectedIndex != index else { return }
        takePicture()
        controller.selectedIndex = index
    }

    /// The page below a Back swipe. A picture keeps the finger, the focus and the keyboard. When the page changed
    /// after its picture, the tab itself shows in its resting position.
    private func pictureOrPage(of tab: AppTab, below top: AppTab) -> BackSlideDestination {
        if let model, let navigator,
            tab != .chronology || !model.chronology.opensAnew(playing: model.playingWork),
            let picture = pictures.picture(
                of: tab, look: look(of: model),
                content: model.tabContent(of: tab, page: navigator.pages(in: tab).last)),
            picture.bounds.size == controller?.view.bounds.size
        {
            return .picture(picture)
        }
        leaving = top
        show(tab)
        return .liveHost(backPage, bar: backBar)
    }

    private func firstResponder(in view: UIView?) -> UIView? {
        guard let view else { return nil }
        if view.isFirstResponder { return view }
        for child in view.subviews {
            if let responder = firstResponder(in: child) { return responder }
        }
        return nil
    }

    private func look(of model: AppModel) -> TabPictures.Look {
        let traits = controller?.traitCollection ?? .current
        return TabPictures.Look(
            style: traits.userInterfaceStyle, contrast: traits.accessibilityContrast,
            textSize: traits.preferredContentSizeCategory, side: side, accent: AccentChoice.shared.family,
            showsTimeline: model.showsTimeline, boldText: traits.legibilityWeight == .bold)
    }

    /// Keeps a picture of the tab that shows, for a later Back swipe to it. Call it before the tab changes.
    func takePicture() {
        guard let model, let navigator, let index = controller?.selectedIndex, AppTab.allCases.indices.contains(index),
            // A page that was never on screen gives a blank picture.
            let page = backPage, page.window != nil
        else { return }
        let tab = AppTab.allCases[index]
        pictures.keep(
            pagePicture(), tab: tab, look: look(of: model),
            content: model.tabContent(of: tab, page: navigator.pages(in: tab).last))
    }

    func removePictures() {
        pictures.removeAll()
    }

    // MARK: Stage

    var backPage: UIView? { controller?.selectedViewController?.viewIfLoaded }

    /// The navigation bar is a sibling of the top controller's view. Its controls stay above the two pictures.
    func pagePicture() -> UIView? {
        guard let host = backPage, host.window != nil, let stage = controller?.view,
            let page = navigationController(in: controller?.selectedViewController)?.topViewController?.view,
            let picture = page.snapshotView(afterScreenUpdates: false)
        else { return nil }
        let whole = UIView(frame: stage.bounds)
        whole.backgroundColor = Palette.backgroundPage.uiColor
        whole.clipsToBounds = true
        picture.frame = page.convert(page.bounds, to: stage)
        whole.addSubview(picture)
        return whole
    }

    var backBar: UIView? {
        navigationController(in: controller?.selectedViewController)?.navigationBar
    }

    func barPicture() -> UIView? {
        guard let stage = controller?.view, let bar = backBar,
            bar.window != nil, !bar.isHidden,
            let picture = bar.snapshotView(afterScreenUpdates: false)
        else { return nil }
        picture.frame = bar.convert(bar.bounds, to: stage)
        return picture
    }

    func cover(with slide: UIView) {
        guard let controller, let stage = controller.view else { return }
        if let playerSheet, playerSheet.superview === stage {
            stage.insertSubview(slide, belowSubview: playerSheet)
        } else if let chrome = controller.tabBarContainer {
            stage.insertSubview(slide, belowSubview: chrome)
        } else {
            stage.addSubview(slide)
        }
    }

    func showSelectedTab() {
        guard let navigator else { return }
        leaving = nil
        show(navigator.selection)
        controller?.view.layoutIfNeeded()
        // A cancelled drag must return focus to the field that had the keyboard.
        if navigator.selection == dragTab, let dragResponder, dragResponder.window != nil {
            _ = dragResponder.becomeFirstResponder()
        }
        dragResponder = nil
        dragTab = nil
    }
}
