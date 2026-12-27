import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

enum ForwardOutcome: Equatable {
    case commit
    case cancel
}

/// A fling projects a quarter second past the lift, as on the forward swipe in the specimen.
struct ForwardSwipeLift {
    let distance: CGFloat
    let velocity: CGFloat
    let width: CGFloat

    var outcome: ForwardOutcome {
        distance + velocity / 4 > width / 2 ? .commit : .cancel
    }
}

/// UIKit has no interactive push gesture. A fresh page follows the right edge pan until the finger lifts.
/// The NavigationStack stays in place until Forward commits.
@MainActor
final class ForwardSwipe: NSObject, UIGestureRecognizerDelegate {
    private lazy var pan: UIScreenEdgePanGestureRecognizer = {
        let pan = ForwardEdgePan(target: self, action: #selector(drag(_:)))
        pan.edges = .right
        pan.delegate = self
        return pan
    }()
    private weak var navigation: UINavigationController?
    private weak var owner: UITabBarController?
    private weak var model: AppModel?
    private weak var navigator: AppNavigator?
    private var canStart: (() -> Bool)?
    private weak var timelineTouchView: UIView?
    private var prepared: AppNavigator.ForwardVisit?
    private var preparing: AppNavigator.ForwardVisit?
    private weak var blockedPop: UIGestureRecognizer?
    private let probe = BackSlideProbe.make(argument: "-traceForwardSlide", identifier: "forward-slide-trace")
    var isActive: Bool { overlay != nil }
    func owns(_ recognizer: UIGestureRecognizer) -> Bool { recognizer === pan }

    private var visit: AppNavigator.ForwardVisit?
    private var overlay: UIView?
    private var previous: UIView?
    private var incoming: UIHostingController<AnyView>?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(voiceOverChanged), name: UIAccessibility.voiceOverStatusDidChangeNotification,
            object: nil)
    }

    @objc private func voiceOverChanged() {
        if UIAccessibility.isVoiceOverRunning { cancel() }
    }

    func configure(
        navigation: UINavigationController?, owner: UITabBarController, model: AppModel, navigator: AppNavigator,
        canStart: @escaping () -> Bool
    ) {
        self.owner = owner
        self.model = model
        self.navigator = navigator
        self.canStart = canStart
        navigator.onForwardInvalidated = { [weak self] in
            self?.cancel()
            self?.owner?.view.setNeedsLayout()
        }
        if let visit, self.navigation !== navigation || !valid(visit) {
            cancel()
        }
        self.navigation = navigation
        prepare()
        // The timeline sits beside the navigation view. Its sideways edge drag must reach the same recognizer.
        if let window = owner.view.window, pan.view !== window {
            window.addGestureRecognizer(pan)
        }
    }

    func detach() {
        cancel()
        clear()
        pan.view?.removeGestureRecognizer(pan)
        navigator?.onForwardInvalidated = nil
    }

    private func prepare() {
        guard let navigator, let model, let next = navigator.forwardVisit(in: navigator.selection),
            prepared?.revision != next.revision, preparing?.revision != next.revision
        else { return }
        preparing = next
        Task { @MainActor in
            await model.preparePortrait(for: next.page)
            guard navigator.isCurrent(next) else { return }
            prepared = next
            preparing = nil
        }
    }

    private func valid(_ visit: AppNavigator.ForwardVisit) -> Bool {
        guard let navigator, let navigation, let owner,
            navigator.isCurrent(visit), canStart?() == true,
            !UIAccessibility.isVoiceOverRunning,
            owner.presentedViewController == nil, navigation.presentedViewController == nil,
            owner.selectedViewController?.presentedViewController == nil,
            owner.view.window?.rootViewController?.presentedViewController == nil,
            navigation.transitionCoordinator == nil
        else { return false }
        return true
    }

    private var available: Bool {
        guard let prepared, !isActive, valid(prepared), let navigation,
            navigation.view.effectiveUserInterfaceLayoutDirection == .leftToRight
        else { return false }
        let pop = navigation.interactivePopGestureRecognizer
        return pop?.state != .began && pop?.state != .changed
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard available, let navigator, let navigation, let owner, let model,
            let touchedView = touch.view
        else { return false }
        let point = touch.location(in: navigation.view)
        let barTop = owner.tabBar.convert(owner.tabBar.bounds, to: navigation.view).minY
        guard navigation.view.bounds.contains(point), point.x >= navigation.view.bounds.maxX - Layout.edge,
            point.y < barTop
        else { return false }
        let onPage = touchedView.isDescendant(of: navigation.view)
        // The mini player, tab bar and sheets cannot begin a Forward swipe.
        let onTimeline = model.showsTimeline && navigator.timelineFrame.contains(touch.location(in: nil))
        guard onPage || onTimeline else { return false }
        timelineTouchView = onTimeline ? touchedView : nil
        // The chart owns its sideways scrub. The navigation bar still takes the edge gesture on its root.
        if !onTimeline, navigator.selection == .chronology, navigator.pages(in: .chronology).isEmpty,
            !navigation.navigationBar.bounds.contains(touch.location(in: navigation.navigationBar))
        {
            return false
        }
        // A cover strip owns its drag even when its content reaches the screen edge.
        var touched: UIView? = touchedView
        while let view = touched {
            if view is UIControl { return false }
            if let scroll = view as? UIScrollView,
                scroll.alwaysBounceHorizontal || scroll.contentSize.width > scroll.bounds.width
            {
                return false
            }
            touched = view.superview
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard available, let navigation, model?.isScrubbing != true else { return false }
        let velocity = pan.velocity(in: navigation.view)
        return -velocity.x > abs(velocity.y)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        // Never delay the window's Back gesture or the native pop.
        guard let navigation, other !== navigation.interactivePopGestureRecognizer,
            !(other is UIScreenEdgePanGestureRecognizer),
            let otherView = other.view
        else { return false }
        return otherView.isDescendant(of: navigation.view)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        guard let timelineTouchView, let navigation, let otherView = other.view,
            timelineTouchView.isDescendant(of: otherView), other !== navigation.interactivePopGestureRecognizer
        else {
            return false
        }
        return other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer) && otherView !== pan.view
    }

    @objc private func drag(_ pan: UIScreenEdgePanGestureRecognizer) {
        guard let navigation else { return }
        let distance = -pan.translation(in: navigation.view).x
        switch pan.state {
        case .began:
            begin(in: navigation)
            update(distance: distance)
        case .changed:
            guard let visit, valid(visit) else {
                cancel()
                return
            }
            update(distance: distance)
        case .ended, .cancelled, .failed:
            guard let overlay, let visit else { return }
            guard valid(visit) else {
                cancel()
                return
            }
            update(distance: distance)
            let velocity = -pan.velocity(in: navigation.view).x
            let lift = ForwardSwipeLift(distance: distance, velocity: velocity, width: overlay.bounds.width)
            settle(outcome: pan.state == .ended ? lift.outcome : .cancel, velocity: velocity)
        default: break
        }
    }

    private func begin(in navigation: UINavigationController) {
        guard let navigator, let model, let owner,
            let visit = prepared, valid(visit),
            let snapshot = navigation.view.snapshotView(afterScreenUpdates: false)
        else { return }
        self.visit = visit
        navigator.forwardSwipeActive = true
        if let pop = navigation.interactivePopGestureRecognizer, pop.isEnabled {
            blockedPop = pop
            pop.isEnabled = false
        }
        probe?.began(width: navigation.view.bounds.width)
        let overlay = UIView(frame: navigation.view.bounds)
        overlay.clipsToBounds = true
        overlay.isUserInteractionEnabled = false
        overlay.accessibilityElementsHidden = true
        snapshot.frame = overlay.bounds
        overlay.addSubview(snapshot)
        let host = UIHostingController(
            rootView: AnyView(
                NavigationStack {
                    PageView(page: visit.page)
                        .modifier(PlaceInsets())
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Back", systemImage: "chevron.backward") {}
                                    .labelStyle(.iconOnly)
                                    .fontWeight(.semibold)
                                    .tint(.primary)
                            }
                            if visit.next != nil {
                                ToolbarSpacer(.fixed, placement: .topBarLeading)
                            }
                            ForwardItem(place: visit.place, next: visit.next)
                        }
                }
                .environment(\.isForwardPreview, true)
                .environment(\.showsBackTip, visit.pages.count >= 1)
                .environment(model)
                .environment(navigator)
                .environment(\.tabRowClearance, Space.s.points)
                .modifier(AccentRoot())))
        owner.addChild(host)
        host.view.frame = overlay.bounds
        host.view.backgroundColor = Palette.backgroundPage.uiColor
        overlay.addSubview(host.view)
        host.didMove(toParent: owner)
        navigation.view.addSubview(overlay)
        self.overlay = overlay
        previous = snapshot
        incoming = host
        update(distance: 0)
    }

    private func update(distance: CGFloat, tracking: Bool = true) {
        guard let overlay, let incoming, let previous else { return }
        let width = overlay.bounds.width
        let travel = min(width, max(0, distance))
        incoming.view.transform = CGAffineTransform(translationX: width - travel, y: 0)
        previous.transform = CGAffineTransform(translationX: -travel / 3, y: 0)
        if tracking { probe?.dragged(to: travel) }
    }

    private func settle(outcome: ForwardOutcome, velocity: CGFloat) {
        guard let overlay, let incoming, let visit else { return }
        let width = overlay.bounds.width
        let distance = width - incoming.view.transform.tx
        let rest = outcome == .commit ? width : 0
        let finish: () -> Void = {
            guard self.overlay === overlay else { return }
            let commits = outcome == .commit && self.valid(visit)
            self.probe?.ended(completes: commits, in: overlay.window)
            self.visit = nil
            if commits, let navigator = self.navigator {
                self.blockedPop?.isEnabled = true
                self.blockedPop = nil
                withoutAnimation { navigator.goForward(visit) }
            }
            // The live NavigationStack needs a layout pass before its preview leaves.
            DispatchQueue.main.async {
                if self.overlay === overlay { self.clear() }
            }
        }
        probe?.settling(incoming.view)
        if UIAccessibility.isReduceMotionEnabled {
            update(distance: rest, tracking: false)
            finish()
        } else {
            Motion.glide.animate(from: distance, to: rest, speed: velocity, reduceMotion: false) {
                self.update(distance: rest, tracking: false)
            } completion: {
                finish()
            }
        }
    }

    private func cancel() {
        guard visit != nil else { return }
        probe?.ended(completes: false, in: overlay?.window)
        clear()
        pan.isEnabled = false
        pan.isEnabled = true
    }

    private func clear() {
        blockedPop?.isEnabled = true
        blockedPop = nil
        navigator?.forwardSwipeActive = false
        incoming?.willMove(toParent: nil)
        incoming?.view.removeFromSuperview()
        incoming?.removeFromParent()
        overlay?.removeFromSuperview()
        incoming = nil
        previous = nil
        overlay = nil
        visit = nil
        owner?.view.setNeedsLayout()
    }
}

/// The first direction owns the touch, even when the finger turns before lift.
enum ForwardEdgeDirection: Equatable {
    case undecided
    case forward
    case control

    func moved(dx: CGFloat, dy: CGFloat) -> Self {
        guard self == .undecided, max(abs(dx), abs(dy)) >= 10 else { return self }
        return dx > abs(dy) ? .forward : .control
    }
}

private final class ForwardEdgePan: UIScreenEdgePanGestureRecognizer {
    private var start: CGPoint?
    private var direction = ForwardEdgeDirection.undecided

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        start = touches.first?.location(in: view)
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let start, let point = touches.first?.location(in: view) {
            direction = direction.moved(dx: start.x - point.x, dy: point.y - start.y)
            if direction == .control {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        start = nil
        direction = .undecided
        super.reset()
    }
}

extension EnvironmentValues {
    @Entry var isForwardPreview = false
}

struct EndsForwardVisit: ViewModifier {
    @Environment(AppNavigator.self) private var navigator: AppNavigator?

    func body(content: Content) -> some View {
        content.onAppear { navigator?.invalidateForward() }
    }
}
