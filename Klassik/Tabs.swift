import SwiftUI
import UIKit

/// The system tab controller keeps each tab and its stack, with room beside its bar for the mini player.
struct TabsView: View {
    @Environment(AppModel.self) private var model
    @State private var navigator: AppNavigator
    @AppStorage(Setting.timelineSide.rawValue) private var side = TimelineSide.standard
    @State private var backTransition = TabBackTransition()
    @State private var playerLayout = PlayerOverlayLayout()
    @State private var tabBarFrame: CGRect?
    /// The corner radius of the display.
    @State private var screenCorner = CGFloat.zero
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
        SystemTabs(
            model: model, navigator: navigator, selection: navigator.selection, backTransition: backTransition,
            side: side,
            reservedWidth: playing ? MiniPlayer.width(height: rowHeight, edgeInset: pillInset) + Space.s.points : 0,
            playerOpen: navigator.isPlayerOpen,
            playerCalls: navigator.playerCalls,
            playerLayout: playerLayout,
            screenCorner: screenCorner,
            accent: AccentChoice.shared.family,
            onLayout: { tabBarFrame = $0 }
        )
        .ignoresSafeArea(.container)
        .background { TabBackSurface(transition: backTransition) }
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
                    let corners = display.concentricCornerRadii(in: CGRect(origin: .zero, size: display.size))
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
                    .onChange(of: corners?.topLeading ?? 0, initial: true) { _, value in screenCorner = value }
                    .onChange(of: inset, initial: true) { _, value in pillInset = value }
                    .onChange(of: stage, initial: true) { _, stage in model.tips.stage = stage }
                }
                .ignoresSafeArea(.container)
            }
        }
        .ignoresSafeArea(.keyboard)
        .environment(navigator)
        .environment(playerLayout)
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
private struct SystemTabs: UIViewControllerRepresentable {
    let model: AppModel
    let navigator: AppNavigator
    let selection: AppTab
    let backTransition: TabBackTransition
    let side: TimelineSide
    let reservedWidth: CGFloat
    let playerOpen: Bool
    let playerCalls: Int
    let playerLayout: PlayerOverlayLayout
    let screenCorner: CGFloat
    /// A new pick updates the controller, so the tab bar takes the new tint.
    let accent: AccentFamily
    let onLayout: @MainActor (CGRect) -> Void

    func makeUIViewController(context: Context) -> TabsController {
        let controller = TabsController()
        controller.model = model
        controller.playerLayout = playerLayout
        model.listeningDataDeleted = { [weak controller] in controller?.removePictures() }
        controller.delegate = context.coordinator
        controller.tabBar.accessibilityIdentifier = "tab-row"
        controller.tabs = AppTab.allCases.map { tab in
            let root: AnyView
            switch tab {
            case .library: root = AnyView(TabStack(tab: tab) { LibraryView() })
            case .chronology: root = AnyView(TabStack(tab: tab) { ChronologyView() })
            case .search: root = AnyView(TabStack(tab: tab) { SearchView() })
            }
            let host = UIHostingController(
                rootView:
                    root
                    .environment(model)
                    .environment(navigator)
                    .environment(playerLayout)
                    .environment(\.tabBackTransition, backTransition)
                    .environment(\.tabRowClearance, Space.s.points)
                    .modifier(AccentRoot()))
            return tab.systemTab(host)
        }
        controller.installPlayer(
            AnyView(
                PlayerOverlayLayer().environment(model).environment(navigator)
                    .environment(playerLayout).modifier(AccentRoot())))
        return controller
    }

    func updateUIViewController(_ controller: TabsController, context: Context) {
        let selected = AppTab.allCases.firstIndex(of: selection) ?? 0
        if controller.selectedIndex != selected {
            controller.takePicture()
            controller.selectedIndex = selected
        }
        controller.navigator = navigator
        controller.playerSheet?.corner = screenCorner
        controller.callPlayer(playerCalls, to: playerOpen ? .up : .down)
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
            // The position in the tab list names the app tab.
            guard let index = controller.tabs.firstIndex(where: { $0 === tab }) else { return false }
            let tapped = AppTab.allCases[index]
            let dismissesCurrent = navigator.isPlayerOpen && navigator.selection == tapped
            if navigator.selection != tapped { (controller as? TabsController)?.takePicture() }
            navigator.selectTab(tapped)
            // UIKit must not pop the selected stack when its tab dismisses the player.
            return !dismissesCurrent
        }
    }
}

private final class TabsController: UITabBarController, UIGestureRecognizerDelegate {
    var model: AppModel?
    var navigator: AppNavigator?
    var backTransition: TabBackTransition?
    private var edgePan: UIScreenEdgePanGestureRecognizer?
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
    private(set) var playerSheet: PlayerSheet?
    var playerLayout = PlayerOverlayLayout()
    private var playerCall = 0
    private var pictures = TabPictures()

    func installPlayer(_ root: AnyView) {
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.backgroundColor = .clear
        // The player gets its insets from the layout. The display insets would change with each point that it moves.
        host.safeAreaRegions = .keyboard
        let sheet = PlayerSheet(content: host.view, layout: playerLayout)
        sheet.turned = { [weak self] end in self?.playerTurned(to: end) }
        sheet.left = { [weak self] in self?.returnFocus() }
        view.addSubview(sheet)
        host.didMove(toParent: self)
        playerSheet = sheet
    }

    private func playerTurned(to end: SheetEnd) {
        switch end {
        case .up where model?.playback.item == nil:
            // The queue ended while the player went down, so it has nothing to show.
            navigator?.closePlayer()
        case .up: navigator?.playerMoved(isOpen: true)
        case .down: navigator?.playerMoved(isOpen: false)
        }
    }

    /// Moves the player for a new command of the navigator. Every other update repeats the last one, and it must not
    /// take the player from a finger.
    func callPlayer(_ call: Int, to end: SheetEnd) {
        guard call != playerCall else { return }
        playerCall = call
        playerSheet?.show(end)
    }

    /// Gives VoiceOver a control that shows when the player and its controls are gone.
    private func returnFocus() {
        guard UIAccessibility.isVoiceOverRunning else { return }
        // The tab that the listener tapped to leave the player keeps the focus.
        if let focused = UIAccessibility.focusedElement(using: .notificationVoiceOver) as? NSObject {
            let frame = focused.accessibilityFrame
            let bar = UIAccessibility.convertToScreenCoordinates(tabBar.bounds, in: tabBar)
            if bar.contains(CGPoint(x: frame.midX, y: frame.midY)) { return }
        }
        guard model?.playback.item != nil else {
            // The mini player leaves with the last item, so the system chooses the first control of the page.
            UIAccessibility.post(notification: .screenChanged, argument: nil)
            return
        }
        Task { [layout = playerLayout] in layout.focusReturns += 1 }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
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
        // A finger that caught the player must not also go back.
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

    private func look(of model: AppModel) -> TabPictures.Look {
        TabPictures.Look(
            style: traitCollection.userInterfaceStyle, contrast: traitCollection.accessibilityContrast,
            textSize: traitCollection.preferredContentSizeCategory, side: side, accent: AccentChoice.shared.family,
            showsTimeline: model.showsTimeline, boldText: traitCollection.legibilityWeight == .bold)
    }

    /// Keeps a picture of the tab that shows, for a later Back swipe to it. Call it before the tab changes.
    func takePicture() {
        guard let model, let navigator, AppTab.allCases.indices.contains(selectedIndex),
            let page = selectedViewController?.viewIfLoaded
        else { return }
        let tab = AppTab.allCases[selectedIndex]
        pictures.take(
            of: page, tab: tab, look: look(of: model),
            content: model.tabContent(of: tab, page: navigator.pages(in: tab).last))
    }

    func removePictures() {
        pictures.removeAll()
    }

    /// Covers the page with the picture of another tab, below the player and the tab bar.
    private func showPicture(of tab: AppTab) -> UIView {
        let picture: UIView
        if let model, let navigator,
            let taken = pictures.picture(
                of: tab, look: look(of: model),
                content: model.tabContent(of: tab, page: navigator.pages(in: tab).last))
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
        if let playerSheet {
            view.insertSubview(picture, belowSubview: playerSheet)
        } else {
            view.addSubview(picture)
        }
        return picture
    }

    @objc private func dragBack(_ pan: UIScreenEdgePanGestureRecognizer) {
        guard let navigator, let backTransition else { return }
        switch pan.state {
        case .began:
            let tab = navigator.selection
            guard let target = navigator.backTarget(for: tab) else { return }
            let bottom = view.bounds.maxY - tabBar.frame.minY
            backTransition.beginDrag(
                pageWidth: view.bounds.width, bottom: bottom,
                showPrevious: { showPicture(of: target.tab) },
                goBack: { navigator.goBack(from: tab) })
        case .changed:
            backTransition.update(distance: pan.translation(in: view).x)
        case .ended, .cancelled, .failed:
            backTransition.endDrag(
                distance: pan.translation(in: view).x, velocity: pan.velocity(in: view).x,
                cancelled: pan.state != .ended, reduceMotion: UIAccessibility.isReduceMotionEnabled)
            // The next Back swipe may start while the page settles, so the gestures follow the new tab now.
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
        playerSheet?.frame = view.bounds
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
            // A view that is in its place stays there: a finger can hold the player during this pass.
            if view.subviews.last !== chrome { view.bringSubviewToFront(chrome) }
            if let playerSheet, view.subviews.dropLast().last !== playerSheet {
                view.insertSubview(playerSheet, belowSubview: chrome)
            }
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

extension AppTab {
    /// Every tab is a plain `UITab`: a `UISearchTab` would draw Search apart in its own circle, and the three
    /// tabs must share one capsule. The Search page draws its own field.
    @MainActor func systemTab(_ host: UIViewController) -> UITab {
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

/// The `NavigationStack` of one tab. Its pages are the stack of the navigator. The back button of a page is the
/// system one. A root has none, so a root that the listener reached from another tab gets an arrow and an
/// edge swipe back to that tab.
struct TabStack<Root: View>: View {
    @Environment(AppNavigator.self) private var navigator
    @Environment(AppModel.self) private var model
    @Environment(\.tabBackTransition) private var backTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tabRowClearance) private var clearance
    let tab: AppTab
    @ViewBuilder let root: Root

    /// True for the page on top of the tab that shows, while the player is closed. A nil page is the root.
    private func isFront(_ page: Page?) -> Bool {
        navigator.selection == tab && !navigator.isPlayerOpen && navigator.pages(in: tab).last == page
    }

    var body: some View {
        let target = navigator.backTarget(for: tab)
        let next = navigator.nextPage(in: tab)
        NavigationStack(
            path: Binding(
                get: { navigator.pages(in: tab) },
                set: { navigator.setPages($0, in: tab) })
        ) {
            root
                .modifier(TabInsets())
                .environment(\.isFrontPage, isFront(nil))
                .toolbar {
                    if let target {
                        ToolbarItem(placement: .topBarLeading) {
                            let name = target.page?.backTitle(in: model.library) ?? target.tab.title
                            Button {
                                if let backTransition {
                                    backTransition.perform(
                                        reduceMotion: reduceMotion, bottom: TabRow.height + clearance
                                    ) {
                                        navigator.goBack(from: tab)
                                    }
                                } else {
                                    navigator.goBack(from: tab)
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
                    ForwardItem(tab: tab, next: next)
                }
                .navigationDestination(for: Page.self) { page in
                    // From the third page on, the back button can jump past the preceding page.
                    // A repeated copy of the first destination gets index 0 and shows no Back tip.
                    let front = isFront(page)
                    let deep = (navigator.pages(in: tab).firstIndex(of: page) ?? 0) >= 1
                    PageView(page: page)
                        .modifier(TabInsets())
                        .modifier(PageForward(tab: tab))
                        .toolbarTip(.back, beside: page.tipControl, when: front && deep)
                        .environment(\.isFrontPage, front)
                }
        }
        .modifier(PlayerCover())
    }
}

/// Hides the page from VoiceOver while the player covers it. Its own view reads the place of the player, so that the
/// page does not draw again.
private struct PlayerCover: ViewModifier {
    @Environment(AppNavigator.self) private var navigator
    @Environment(PlayerOverlayLayout.self) private var layout

    func body(content: Content) -> some View {
        content.accessibilityHidden(layout.coversPage(isOpen: navigator.isPlayerOpen))
    }
}

extension Page {
    fileprivate var tipControl: TipControl? {
        switch self {
        case .composer, .performer: .favourite
        case .work: .recording
        default: nil
        }
    }
}

/// Keeps the last rows of a page clear of the tab row, and the scroll indicator clear of the timeline.
/// Each page needs its own inset: an inset on the `NavigationStack` does not move the last rows of a pushed List.
/// UIKit keeps the native tab bar visible as the page stack changes.
private struct TabInsets: ViewModifier {
    @Environment(AppModel.self) private var model
    @AppStorage(Setting.timelineSide.rawValue) private var side = TimelineSide.standard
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

extension EnvironmentValues {
    @Entry var tabBackTransition: TabBackTransition? = nil
    /// The height above the bottom safe area that the tab row takes, with its gap.
    @Entry var tabRowClearance = TabRow.clearance(safeArea: 0)
}
