import SwiftUI
import UIKit

/// A probe that never ships: the ways to tell iOS that Back and Forward of two pages are the same buttons.
/// `-barProbe <name>` picks one.
enum BarProbe: String {
    /// The items of the app as they are. Only the tools of the probe run.
    case today
    /// The system Back. Forward is a toolbar item with one ID on every page.
    case ids
    /// The items of today. Forward gets one `UIBarButtonItem.identifier` on every page.
    case tags
    /// An own Back with one ID on every page in the place of the system Back, and Forward with its ID.
    case pair

    static let current = LaunchArgument.barProbe.value().flatMap(BarProbe.init(rawValue:))

    /// True when `BarProbeItems` draws the leading items in the place of the app.
    static var drawsItems: Bool { current == .ids || current == .pair }
}

/// The leading items of a candidate, and the spy that reads what UIKit got.
struct BarProbeItems: ViewModifier {
    @Environment(AppNavigator.self) private var navigator
    let tab: AppTab
    let isRoot: Bool

    func body(content: Content) -> some View {
        if BarProbe.current == nil {
            content
        } else if BarProbe.drawsItems {
            let next = navigator.nextPage(in: tab)
            let ownsBack = BarProbe.current == .pair && !isRoot
            let showsBack = ownsBack || (isRoot && (navigator.backTarget(for: tab) != nil || next != nil))
            content
                .navigationBarBackButtonHidden(ownsBack)
                .toolbar(id: "way") {
                    if showsBack {
                        ToolbarItem(id: "back", placement: .topBarLeading) { BarProbeBack(tab: tab, isRoot: isRoot) }
                    }
                    if showsBack, next != nil {
                        ToolbarSpacer(.fixed, placement: .topBarLeading)
                    }
                    if let next {
                        ToolbarItem(id: "forward", placement: .topBarLeading) { ForwardButton(tab: tab, page: next) }
                    }
                }
                .background { BarProbeSpy(hasForward: next != nil, isRoot: isRoot) }
        } else {
            content
                .background { BarProbeSpy(hasForward: navigator.nextPage(in: tab) != nil, isRoot: isRoot) }
        }
    }
}

/// Back of the app: to the page before, or from the first page to the tab before.
private struct BarProbeBack: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.tabBackTransition) private var backTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tab: AppTab
    let isRoot: Bool

    var body: some View {
        let target = navigator.backTarget(for: tab)
        Button {
            if !isRoot {
                navigator.back()
            } else if let backTransition {
                backTransition.perform(reduceMotion: reduceMotion) { navigator.goBack(from: tab) }
            } else {
                navigator.goBack(from: tab)
            }
        } label: {
            Image(systemName: "chevron.backward")
                .fontWeight(.semibold)
        }
        .tint(.primary)
        .disabled(isRoot && target == nil)
        .accessibilityLabel(target?.page?.backTitle(in: model.library) ?? target?.tab.title ?? L("Back"))
        .accessibilityIdentifier(isRoot ? "place-back" : "probe-back")
    }
}

private struct BarProbeSpy: UIViewControllerRepresentable {
    let hasForward: Bool
    let isRoot: Bool

    func makeUIViewController(context: Context) -> BarProbeController { BarProbeController() }

    func updateUIViewController(_ controller: BarProbeController, context: Context) {
        controller.hasForward = hasForward
        controller.isRoot = isRoot
        controller.read("update")
    }
}

/// Reads the bar items that SwiftUI gives to UIKit, sets the identifiers of the candidate `tags`, and slows the window.
private final class BarProbeController: UIViewController {
    /// A page change takes a few tenths of a second, in which XCTest takes few pictures.
    private static let speed: Float = 0.25

    /// The walk reads the last lines here, because the console of the app does not reach its log.
    private static var lines: [String] = []
    private static let element: UIView = {
        let view = UIView(frame: CGRect(origin: .zero, size: CGSize(width: 1, height: 1)))
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "bar-probe"
        return view
    }()

    var hasForward = false
    var isRoot = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        read("willAppear")
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        slow()
        read("isAppearing")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        read("didAppear")
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if BarProbe.current == .tags { tag() }
    }

    /// The controller of the page on the navigation stack, whose navigation item the bar shows.
    private var page: UIViewController? {
        var controller: UIViewController? = self
        while let here = controller, !(here.parent is UINavigationController) { controller = here.parent }
        return controller
    }

    private var items: [UIBarButtonItem] {
        page?.navigationItem.leadingItemGroups.flatMap(\.barButtonItems) ?? []
    }

    /// Forward is the last leading item, and the arrow of a first page is the first one.
    private func tag() {
        let items = items
        if isRoot, items.count > (hasForward ? 1 : 0) { items.first?.identifier = "back" }
        if hasForward { items.last?.identifier = "forward" }
    }

    func read(_ event: String) {
        if BarProbe.current == .tags { tag() }
        let found = items.map { ($0.identifier ?? "none") + ($0.customView == nil ? "" : "+view") }
        let name = page?.navigationItem.title ?? "no title"
        Self.lines = Array(Self.lines.suffix(7)) + ["\(event) \(name): [\(found.joined(separator: ", "))]"]
        Self.element.accessibilityValue = Self.lines.joined(separator: "\n")
        if let window = view.window, Self.element.superview !== window { window.addSubview(Self.element) }
    }

    /// Slows every animation of the window. The layer keeps its present time, so a running animation does not jump.
    private func slow() {
        guard let layer = view.window?.layer, layer.speed != Self.speed else { return }
        let now = CACurrentMediaTime()
        layer.timeOffset = layer.convertTime(now, from: nil)
        layer.beginTime = now
        layer.speed = Self.speed
    }
}
