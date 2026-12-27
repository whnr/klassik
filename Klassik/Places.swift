import SwiftUI
import TipKit
import UIKit

/// The system tab controller keeps each place and its stack, with room beside its bar for the mini player.
struct PlacesView: View {
    @Environment(AppModel.self) private var model
    @State private var navigator: AppNavigator
    @AppStorage(TimelineSide.storageKey) private var side = TimelineSide.standard
    @State private var backTransition = PlaceBackTransition()
    @State private var tabBarFrame: CGRect?
    @State private var pillInset = Measure.timeline + Space.xs.points
    @ScaledMetric(relativeTo: .body) private var tipRoom = TipStage.standardRoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The mini player and the timeline come from below, as the next item in the player does.
    private static let rise = AnyTransition.offset(y: Layout.riseIn).combined(with: .opacity)

    /// `first` is the page that the listener chose in Onboarding.
    init(opening first: Page? = nil) {
        _navigator = State(initialValue: AppNavigator(opening: first))
    }

    var body: some View {
        let playing = model.showsTimeline
        let rowHeight = tabBarFrame?.height ?? TabRow.height
        SystemPlaces(
            model: model, navigator: navigator, selection: navigator.selection, backTransition: backTransition,
            side: side,
            reservedWidth: playing ? MiniPlayer.width(height: rowHeight, edgeInset: pillInset) + Space.s.points : 0,
            playerOpen: navigator.isPlayerOpen,
            accent: AccentChoice.shared.family,
            onLayout: { tabBarFrame = $0 }
        )
        .ignoresSafeArea(.container)
        .background { PlaceBackSurface(transition: backTransition) }
        .overlay {
            GeometryReader { safe in
                let insets = safe.safeAreaInsets
                GeometryReader { display in
                    let gap =
                        tabBarFrame.map {
                            max(0, display.frame(in: .global).maxY - $0.maxY)
                        } ?? TabRow.gap(safeArea: insets.bottom)
                    // The bar frame stays pinned under a keyboard, so the row position comes from it, not the display.
                    let rowTop =
                        tabBarFrame.map { $0.minY - display.frame(in: .global).minY }
                        ?? display.size.height - gap - rowHeight
                    let area = CGRect(
                        x: display.frame(in: .global).minX, y: display.frame(in: .global).minY + insets.top,
                        width: display.size.width, height: max(0, rowTop - insets.top))
                    let stage = TipStage(area: area, room: tipRoom)
                    let inset = MiniPlayer.coverInset(in: display, side: side, bottom: gap, height: rowHeight)
                    ZStack(alignment: .top) {
                        if playing {
                            VStack(spacing: 0) {
                                TimelineBarView(side: side)
                                HStack(spacing: 0) {
                                    if side == .right { Spacer(minLength: 0) }
                                    MiniPlayer(side: side, height: rowHeight, edgeInset: pillInset)
                                    if side == .left { Spacer(minLength: 0) }
                                }
                                .frame(height: rowHeight)
                                .accessibilityElement(children: .contain)
                            }
                            // Keyboard safe-area changes must not shorten the timeline above the native bar.
                            .frame(height: max(0, rowTop + rowHeight - insets.top))
                            .padding(.top, insets.top)
                            .transition(reduceMotion ? .opacity : Self.rise)
                        }
                    }
                    .motion(.rise, value: playing)
                    .onChange(of: inset, initial: true) { _, value in pillInset = value }
                    .onChange(of: stage, initial: true) { _, stage in model.tips.stage = stage }
                }
                .ignoresSafeArea(.container)
            }
        }
        .ignoresSafeArea(.keyboard)
        .environment(navigator)
    }
}

/// A hosting controller starts its own environment, so the root of each host reads the accent pick itself.
/// The read observes the pick, so every control under it takes a new family at once.
private struct AccentRoot: ViewModifier {
    func body(content: Content) -> some View {
        content
            .tint(Palette.tint)
            .environment(\.accentFamily, AccentChoice.shared.family)
    }
}

/// UIKit supplies glass selection, drag tracking and accessibility. Only the bar's available width changes.
private struct SystemPlaces: UIViewControllerRepresentable {
    let model: AppModel
    let navigator: AppNavigator
    let selection: Place
    let backTransition: PlaceBackTransition
    let side: TimelineSide
    let reservedWidth: CGFloat
    let playerOpen: Bool
    /// A new pick updates the controller, so the tab bar takes the new tint.
    let accent: AccentFamily
    let onLayout: @MainActor (CGRect) -> Void

    func makeUIViewController(context: Context) -> PlacesController {
        let controller = PlacesController()
        controller.model = model
        model.listeningDataDeleted = { [weak controller] in controller?.removePictures() }
        navigator.isHeld = { [weak controller] in controller?.holdsPages == true }
        controller.delegate = context.coordinator
        controller.tabBar.accessibilityIdentifier = "tab-row"
        controller.tabs = Place.allCases.map { place in
            let root: AnyView
            switch place {
            case .library: root = AnyView(PlaceStack(place: place) { LibraryView() })
            case .chronology: root = AnyView(PlaceStack(place: place) { ChronologyView() })
            case .search: root = AnyView(PlaceStack(place: place) { SearchView() })
            }
            let host = UIHostingController(
                rootView:
                    root
                    .environment(model)
                    .environment(navigator)
                    .environment(\.placeBackTransition, backTransition)
                    .environment(\.tabRowClearance, Space.s.points)
                    .modifier(AccentRoot()))
            return place.tab(host)
        }
        controller.installPlayer(
            AnyView(
                PlayerOverlayLayer().environment(model).environment(navigator)
                    .environment(controller.playerLayout).modifier(AccentRoot())))
        return controller
    }

    func updateUIViewController(_ controller: PlacesController, context: Context) {
        let selected = Place.allCases.firstIndex(of: selection) ?? 0
        if controller.selectedIndex != selected {
            controller.takePicture()
            controller.selectedIndex = selected
        }
        controller.playerHost?.view.isUserInteractionEnabled = playerOpen
        controller.navigator = navigator
        controller.backTransition = backTransition
        backTransition.onCompletion = { [weak controller] in controller?.view.setNeedsLayout() }
        controller.onLayout = onLayout
        controller.reservedWidth = reservedWidth
        controller.side = side
        controller.tabBar.tintColor = UIColor(named: Palette.tint.assetName(in: accent))
        controller.view.setNeedsLayout()
    }

    func makeCoordinator() -> Coordinator { Coordinator(navigator: navigator) }

    final class Coordinator: NSObject, UITabBarControllerDelegate {
        let navigator: AppNavigator

        init(navigator: AppNavigator) { self.navigator = navigator }

        func tabBarController(_ controller: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
            // The position in the tab list names the place.
            guard let index = controller.tabs.firstIndex(where: { $0 === tab }) else { return false }
            let place = Place.allCases[index]
            let dismissesCurrent = navigator.isPlayerOpen && navigator.selection == place
            if navigator.selection != place { (controller as? PlacesController)?.takePicture() }
            navigator.selectTab(place)
            // UIKit must not pop the selected stack when its tab dismisses the player.
            return !dismissesCurrent
        }
    }
}

private final class PlacesController: UITabBarController, UIGestureRecognizerDelegate {
    var model: AppModel?
    var navigator: AppNavigator?
    var backTransition: PlaceBackTransition?
    private var edgePan: UIScreenEdgePanGestureRecognizer?
    private lazy var forwardSwipe = ForwardSwipe(
        target: { [weak self] in self?.forwardTarget() },
        open: { [weak self] step in self?.goForward(step) })
    private weak var nativePan: UIGestureRecognizer?
    private weak var nativePanView: UIView?
    var reservedWidth: CGFloat = 0
    var side = TimelineSide.right
    var onLayout: (@MainActor (CGRect) -> Void)?
    private var reportedFrame: CGRect?
    private var restingFrame: CGRect?
    private var keyboardVisible = false
    /// Set when the keyboard closes. The tab labels then measure their text again.
    private var remeasuresLabels = false
    /// The pass after the first remeasure: the bar has its final, narrow frame then, and the labels must fit it.
    private var remeasuresAtFinalFrame = false
    /// The frame that the last layout pass gave the bar. UIKit's container can lay the bar out again at the full
    /// width without a new pass of this controller, which puts the tabs under the mini player.
    private var barFrame: CGRect?
    private var barFrameObservations: [NSKeyValueObservation] = []
    private var barRepairs = 0
    private(set) var playerHost: UIHostingController<AnyView>?
    let playerLayout = PlayerOverlayLayout()
    private var pictures = PlacePictures()

    func installPlayer(_ root: AnyView) {
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        view.addSubview(host.view)
        host.didMove(toParent: self)
        playerHost = host
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        forwardSwipe.install(in: view)
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardDidHideNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyboardVisibilityChanged(_:)), name: name, object: nil)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func keyboardVisibilityChanged(_ notification: Notification) {
        keyboardVisible = notification.name == UIResponder.keyboardWillShowNotification
        if !keyboardVisible { remeasuresLabels = true }
        barRepairs = 0
        view.setNeedsLayout()
    }

    /// The timeline is outside the navigation view. The window lets UIKit receive an edge touch through it.
    private func configureBackGesture() {
        guard backTransition?.isTracking != true, let navigator, let window = view.window else { return }
        if nativePan?.state == .began || nativePan?.state == .changed { return }
        if edgePan == nil {
            let pan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(dragBack(_:)))
            pan.edges = .left
            pan.delegate = self
            window.addGestureRecognizer(pan)
            edgePan = pan
        }
        let root = navigator.pages(in: navigator.selection).isEmpty
        edgePan?.isEnabled = root && !navigator.isPlayerOpen && navigator.backTarget(for: navigator.selection) != nil
        let navigation = navigationController(in: selectedViewController)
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
            backTransition?.isTracking != true, let navigator,
            navigator.pages(in: navigator.selection).isEmpty,
            !navigator.isPlayerOpen, navigator.backTarget(for: navigator.selection) != nil
        else { return false }
        let velocity = pan.velocity(in: view)
        return velocity.x > abs(velocity.y)
    }

    /// The timeline keeps taps and vertical scrubs; its horizontal drag must not block a cross-tab Back gesture.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        // Row taps must fail when Back begins; only the timeline's continuous drag can run beside it.
        (gestureRecognizer === edgePan || other === edgePan) && other is UIPanGestureRecognizer
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === edgePan
    }

    /// True while a sheet lies over the pages, or a push, a pop or a swipe back moves them.
    var holdsPages: Bool {
        backTransition?.isTracking == true || SystemPresentation.isUp
            || navigationController(in: selectedViewController)?.transitionCoordinator != nil
    }

    private func forwardTarget() -> (view: UIView, step: AppNavigator.ForwardStep)? {
        guard let model, let navigator,
            let step = navigator.swipeStep(timeline: model.showsTimeline ? side : nil),
            let view = navigationController(in: selectedViewController)?.viewIfLoaded
        else { return nil }
        return (view: view, step: step)
    }

    private func goForward(_ step: AppNavigator.ForwardStep) {
        guard let model, let navigator else { return }
        Task { await model.goForward(step, with: navigator) }
    }

    private func navigationController(in controller: UIViewController?) -> UINavigationController? {
        if let navigation = controller as? UINavigationController { return navigation }
        for child in controller?.children ?? [] {
            if let navigation = navigationController(in: child) { return navigation }
        }
        return nil
    }

    private func look(of model: AppModel) -> PlacePictures.Look {
        PlacePictures.Look(
            style: traitCollection.userInterfaceStyle, contrast: traitCollection.accessibilityContrast,
            textSize: traitCollection.preferredContentSizeCategory, side: side, accent: AccentChoice.shared.family,
            showsTimeline: model.showsTimeline, boldText: traitCollection.legibilityWeight == .bold)
    }

    /// Keeps a picture of the place that shows, for a later Back swipe to it. Call it before the tab changes.
    func takePicture() {
        guard let model, let navigator, Place.allCases.indices.contains(selectedIndex),
            let page = selectedViewController?.viewIfLoaded
        else { return }
        let place = Place.allCases[selectedIndex]
        pictures.take(
            of: page, place: place, look: look(of: model),
            content: model.placeContent(of: place, page: navigator.pages(in: place).last))
    }

    func removePictures() {
        pictures.removeAll()
    }

    /// Covers the page with the picture of another place, below the player and the tab bar.
    private func showPicture(of place: Place) -> UIView {
        let picture: UIView
        if let model, let navigator,
            let taken = pictures.picture(
                of: place, look: look(of: model),
                content: model.placeContent(of: place, page: navigator.pages(in: place).last))
        {
            picture = taken
        } else {
            // An empty page is better than a picture with the wrong look or old content.
            picture = UIView(frame: view.bounds)
            picture.backgroundColor = Palette.backgroundPage.uiColor
        }
        // A touch during the settling animation must reach the page below.
        picture.isUserInteractionEnabled = false
        picture.accessibilityElementsHidden = true
        if let player = playerHost?.view {
            view.insertSubview(picture, belowSubview: player)
        } else {
            view.addSubview(picture)
        }
        return picture
    }

    @objc private func dragBack(_ pan: UIScreenEdgePanGestureRecognizer) {
        guard let navigator, let backTransition else { return }
        switch pan.state {
        case .began:
            let place = navigator.selection
            guard let target = navigator.backTarget(for: place) else { return }
            let bottom = view.bounds.maxY - tabBar.frame.minY
            backTransition.beginDrag(
                pageWidth: view.bounds.width, bottom: bottom,
                showPrevious: { showPicture(of: target.place) },
                goBack: { navigator.goBack(from: place) })
        case .changed:
            backTransition.update(distance: pan.translation(in: view).x)
        case .ended, .cancelled, .failed:
            backTransition.endDrag(
                distance: pan.translation(in: view).x, velocity: pan.velocity(in: view).x,
                cancelled: pan.state != .ended, reduceMotion: UIAccessibility.isReduceMotionEnabled)
            // The next Back swipe may start while the page settles, so the gestures follow the new place now.
            view.setNeedsLayout()
        default: break
        }
    }

    /// Marks the views inside the bar for a new measure. The bar keeps its own size: a new size of the bar marks its
    /// container for layout, and that layout gives the bar the full screen width.
    private func invalidateLayout(inside view: UIView) {
        for child in view.subviews {
            child.invalidateIntrinsicContentSize()
            child.setNeedsLayout()
            invalidateLayout(inside: child)
        }
    }

    /// Puts the bar back at the frame of the last pass when the container moves it. A few repairs only: a container
    /// that always disagrees must not start a loop.
    private func observeBarFrame() {
        guard barFrameObservations.isEmpty else { return }
        // UIKit can move the bar through its layer, which a key path of the view frame does not report.
        barFrameObservations = [
            tabBar.layer.observe(\.bounds) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.repairBarFrame() }
            },
            tabBar.layer.observe(\.position) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.repairBarFrame() }
            },
        ]
    }

    private func repairBarFrame() {
        guard let barFrame, tabBar.frame != barFrame, barRepairs < 6 else { return }
        barRepairs += 1
        Task { @MainActor [weak self] in self?.view.setNeedsLayout() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        configureBackGesture()
        var frame = tabBar.frame
        if let barFrame, tabBar.frame == barFrame { barRepairs = 0 }
        // UIKit removes the home-indicator inset under a keyboard.
        // Playback controls must keep the resting bar position.
        if keyboardVisible, let restingFrame {
            frame.origin.y = restingFrame.minY
            frame.size.height = restingFrame.height
        } else {
            restingFrame = frame
        }
        frame.origin.x = side == .left ? reservedWidth : 0
        frame.size.width = max(0, view.bounds.width - reservedWidth)
        if remeasuresAtFinalFrame {
            // The bar is at its final, narrow frame. Only the items measure again: a new bar frame here would let
            // the container of the bar lay out at the full screen width after this pass.
            remeasuresAtFinalFrame = false
            tabBar.frame = frame
            invalidateLayout(inside: tabBar)
            tabBar.layoutIfNeeded()
        } else if remeasuresLabels {
            // After a keyboard the labels can stay truncated: the resting frame is unchanged, so UIKit does not lay
            // the items out again. A changed width forces a new layout of each item.
            remeasuresLabels = false
            invalidateLayout(inside: tabBar)
            tabBar.frame = frame.insetBy(dx: 1, dy: 0)
            tabBar.layoutIfNeeded()
            tabBar.frame = frame
            // The container of the bar can still lay out after this pass and give the bar the full screen width,
            // which puts the tabs under the mini player. The next pass puts the bar back beside it and
            // measures the labels at that narrow width.
            Task { @MainActor [weak self] in
                self?.remeasuresAtFinalFrame = true
                self?.view.setNeedsLayout()
            }
        }
        tabBar.frame = frame
        barFrame = frame
        observeBarFrame()
        playerHost?.view.frame = view.bounds
        let top = view.window?.safeAreaInsets.top ?? view.safeAreaInsets.top
        let bottom = PlayerOverlayLayout.bottomInset(
            viewBottom: view.bounds.maxY, tabTop: tabBar.convert(tabBar.bounds, to: view).minY,
            keyboardVisible: keyboardVisible)
        if playerLayout.top != top || playerLayout.bottom != bottom {
            Task { @MainActor [layout = playerLayout] in
                layout.top = top
                layout.bottom = bottom
            }
        }
        // UIKit nests the native bar inside a container. The player belongs below that whole container.
        var chrome: UIView = tabBar
        while let parent = chrome.superview, parent !== view { chrome = parent }
        if chrome.superview === view {
            view.bringSubviewToFront(chrome)
            if let playerHost { view.insertSubview(playerHost.view, belowSubview: chrome) }
        }
        // SwiftUI's display reader measures in global coordinates, so the bar reports its window coordinates.
        let bar = tabBar.convert(tabBar.bounds, to: nil)
        // The bar frame also holds the safe-area gap, so its height is not the capsule's. The pill height is the
        // fixed capsule height; only the position and width come from the bar.
        let content = CGRect(x: bar.minX, y: bar.minY, width: bar.width, height: TabRow.height)
        if reportedFrame != content, let onLayout {
            reportedFrame = content
            Task { @MainActor in onLayout(content) }
        }
    }
}

extension Place {
    /// Every place is a plain `UITab`: a `UISearchTab` would draw Search apart in its own circle, and the three
    /// tabs must share one capsule. The Search page draws its own field.
    @MainActor func tab(_ host: UIViewController) -> UITab {
        let tab = UITab(title: title, image: image, identifier: rawValue) { _ in host }
        // UITab declares no accessibility identifier. In a Release build a protocol cast of the tab is a forced
        // cast that stops the app at launch. A run-time check of the setter is safe in every build.
        let identifier = #selector(setter: UIAccessibilityIdentification.accessibilityIdentifier)
        if tab.responds(to: identifier) { tab.perform(identifier, with: "tab-\(rawValue)") }
        return tab
    }

    /// Chronology draws the specimen lifelines. It is a template image, so the tab
    /// bar tints it as it tints a system symbol.
    var image: UIImage? {
        switch self {
        case .library: UIImage(systemName: "books.vertical")
        case .chronology: UIImage(named: "Chronology")
        case .search: UIImage(systemName: "magnifyingglass")
        }
    }
}

/// Playback controls align with the native tab bar; their safe-area gap keeps the square cover clear.
enum TabRow {
    // The iOS 27 floating capsule is 62 points high. Its content guide is 49 points high.
    nonisolated static let height: CGFloat = 62

    nonisolated static func gap(safeArea bottom: CGFloat) -> CGFloat {
        max(bottom, Space.s.points)
    }

    nonisolated static func clearance(safeArea bottom: CGFloat) -> CGFloat {
        max(0, gap(safeArea: bottom) + height + Space.s.points - bottom)
    }
}

/// The `NavigationStack` of one place. Its pages are the stack of the navigator. The back button of a page is the
/// system one. A root has none, so a root that the listener reached from another place gets an arrow and an
/// edge swipe back to that place.
struct PlaceStack<Root: View>: View {
    @Environment(AppNavigator.self) private var navigator
    @Environment(AppModel.self) private var model
    @Environment(\.placeBackTransition) private var backTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tabRowClearance) private var clearance
    let place: Place
    @ViewBuilder let root: Root

    /// True for the page on top of the place that shows, while the player is closed. A nil page is the root.
    private func isFront(_ page: Page?) -> Bool {
        navigator.selection == place && !navigator.isPlayerOpen && navigator.pages(in: place).last == page
    }

    var body: some View {
        let target = navigator.backTarget(for: place)
        let next = navigator.nextPage(in: place)
        NavigationStack(
            path: Binding(
                get: { navigator.pages(in: place) },
                set: { navigator.setPages($0, in: place) })
        ) {
            root
                .modifier(PlaceInsets())
                .environment(\.isFrontPage, isFront(nil))
                .toolbar {
                    if let target {
                        ToolbarItem(placement: .topBarLeading) {
                            let name = target.page?.backTitle(in: model.library) ?? target.place.title
                            Button {
                                if let backTransition {
                                    backTransition.perform(
                                        reduceMotion: reduceMotion, bottom: TabRow.height + clearance
                                    ) {
                                        navigator.goBack(from: place)
                                    }
                                } else {
                                    navigator.goBack(from: place)
                                }
                            } label: {
                                // The system back button of iOS 27 draws the chevron only. The label keeps the name.
                                Image(systemName: "chevron.backward")
                                    .fontWeight(.semibold)
                            }
                            // The system back button draws in the primary colour, not in the tint of the app.
                            .tint(.primary)
                            .accessibilityLabel(name)
                            .accessibilityIdentifier("place-back")
                        }
                    } else if next != nil {
                        // It keeps Forward at its place on every page, so one tap too many on Back does nothing.
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Back", systemImage: "chevron.backward") {}
                                .labelStyle(.iconOnly)
                                .fontWeight(.semibold)
                                .disabled(true)
                                .accessibilityIdentifier("no-back")
                        }
                    }
                    if next != nil {
                        // Each button has its own glass, as beside the system back button.
                        ToolbarSpacer(.fixed, placement: .topBarLeading)
                    }
                    ForwardItem(next: next)
                }
                .navigationDestination(for: Page.self) { page in
                    // From the second page on, the back button has a pages menu behind it.
                    // A repeated copy of the first page gets index 0 and shows no back tip.
                    let front = isFront(page)
                    let deep = (navigator.pages(in: place).firstIndex(of: page) ?? 0) >= 1
                    PageView(page: page)
                        .modifier(PlaceInsets())
                        .modifier(PageForward(place: place))
                        .modifier(BackTipOpening(page: page, eligible: front && deep))
                        .environment(\.isFrontPage, front)
                }
        }
        .accessibilityHidden(navigator.isPlayerOpen)
    }
}

/// Keeps the last rows of a page clear of the tab row, and the scroll indicator clear of the timeline.
/// Each page needs its own inset: an inset on the `NavigationStack` does not move the last rows of a pushed List.
/// UIKit keeps the native tab bar visible as the page stack changes.
private struct PlaceInsets: ViewModifier {
    @Environment(AppModel.self) private var model
    @AppStorage(TimelineSide.storageKey) private var side = TimelineSide.standard
    @Environment(\.tabRowClearance) private var clearance

    func body(content: Content) -> some View {
        let beside = model.playback.item != nil && side == .right ? Measure.timeline : 0
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear
                    .frame(height: clearance)
                    .allowsHitTesting(false)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .toolbarBackground(.hidden, for: .navigationBar)
            // The bar shows no title. The navigation title still names the back button of the next page.
            .toolbar(removing: .title)
            .contentMargins(.trailing, beside, for: .scrollIndicators)
    }
}

/// Tells the listener once that the back button opens a list of the pages behind it.
struct BackTip: Tip {
    static let shownKey = "backTipShown"

    var title: Text { Text("Hold Back to Go Further") }
    var message: Text? { Text("Touch and hold the back button to jump to any page behind this one.") }
    var image: Image? { Image(systemName: "chevron.backward") }
    var options: [any TipOption] { [Tips.MaxDisplayCount(1)] }
}

/// Registers a page opening even when its back tip row is not in the list yet.
private struct BackTipOpening: ViewModifier {
    @Environment(AppModel.self) private var model
    @AppStorage(BackTip.shownKey) private var hasShown = false
    @State private var anchor = UUID()
    let page: Page
    let eligible: Bool

    private var control: TipControl? {
        switch page {
        case .composer, .performer: .favourite
        case .work: .recording
        default: nil
        }
    }

    private var offersBack: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        let testing = arguments.contains("-resetServer") && arguments.contains("-showTips")
        return eligible && (!hasShown || model.tips.backAnchor == anchor || testing)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.backTipAnchor, anchor)
            .onChange(of: offersBack, initial: true) { _, offers in
                if offers {
                    model.tips.offerBack(from: anchor, beside: control)
                } else {
                    model.tips.withdrawBack(anchor)
                }
            }
            .onAppear {
                if offersBack { model.tips.offerBack(from: anchor, beside: control) }
            }
            .onDisappear { model.tips.withdrawBack(anchor) }
    }
}

/// The row of the tip in a list. The desk gives it the turn of this page opening.
struct BackTipRow: View {
    @Environment(\.backTipAnchor) private var anchor
    @Environment(AppModel.self) private var model: AppModel?
    @AppStorage(BackTip.shownKey) private var hasShown = false

    var body: some View {
        if let anchor, model?.tips.backAnchor == anchor {
            TipView(BackTip())
                .tipViewStyle(
                    PageTipStyle {
                        // TipKit can record its display count after the listener has already left the page.
                        hasShown = true
                        BackTipProbe.publish()
                    }
                )
                .tipBackground(Palette.backgroundRow.color)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }
}

/// A tip in the type and colours of a page row: the title in ink, the message one level quieter, the mark in
/// the tint of the app.
struct PageTipStyle: TipViewStyle {
    let onDisplay: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m.points) {
            configuration.image?
                .typeStyle(.headline)
                .foregroundStyle(Palette.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                configuration.title?
                    .typeStyle(.headline)
                    .foregroundStyle(Palette.textPrimary)
                configuration.message?
                    .typeStyle(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                configuration.tip.invalidate(reason: .tipClosed)
            } label: {
                Image(systemName: "xmark")
                    .typeStyle(.footnote)
                    .foregroundStyle(Palette.textTertiary)
            }
            .buttonStyle(FlatPress())
            .accessibilityLabel("Close Tip")
            .accessibilityIdentifier("back-tip-close")
        }
        // The row insets of the list give the page edges; the tip adds only its height.
        .padding(.vertical, Space.l.points)
        .accessibilityElement(children: .contain)
        .onAppear(perform: onDisplay)
    }
}

/// TipKit owns its accessibility tree. The walk reads the persisted record through a separate window element.
@MainActor
private enum BackTipProbe {
    private static let element: UIView = {
        let view = UIView(frame: CGRect(origin: .zero, size: CGSize(width: 1, height: 1)))
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "back-tip-record"
        return view
    }()

    static func publish() {
        guard ProcessInfo.processInfo.arguments.contains("-tipRules") else { return }
        guard
            let window = UIApplication.shared.connectedScenes
                .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first
        else { return }
        element.accessibilityValue = String(UserDefaults.standard.bool(forKey: BackTip.shownKey))
        if element.superview !== window { window.addSubview(element) }
    }
}

extension EnvironmentValues {
    @Entry var placeBackTransition: PlaceBackTransition? = nil
    /// Identifies the page opening whose back tip can take a turn.
    @Entry var backTipAnchor: UUID? = nil
    /// The height above the bottom safe area that the tab row takes, with its gap.
    @Entry var tabRowClearance = TabRow.clearance(safeArea: 0)
}
