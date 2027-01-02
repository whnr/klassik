import SwiftUI
import UIKit

/// Experimental toolbar arrangements for the video walk.
enum BarProbe: String {
    case today, ids, always, trailing, rootMatch, control

    static let current = LaunchArgument.barProbe.value().flatMap(BarProbe.init(rawValue:))
    static var drawsItems: Bool {
        guard let current else { return false }
        return current != .today && current != .control
    }
    static var keepsForward: Bool { current == .always || current == .rootMatch }
}

struct BarProbeItems: ViewModifier {
    @Environment(AppNavigator.self) private var navigator
    let tab: AppTab
    let isRoot: Bool
    /// The page that the slot of the app names, so a candidate differs from the app in its items only.
    let next: Page?

    func body(content: Content) -> some View {
        if BarProbe.drawsItems {
            let showsForward = BarProbe.keepsForward || next != nil
            let showsBack = isRoot && (navigator.backTarget(for: tab) != nil || showsForward)
            let placement: ToolbarItemPlacement = BarProbe.current == .trailing ? .topBarTrailing : .topBarLeading
            content
                .toolbar(id: "way") {
                    if showsBack {
                        ToolbarItem(id: "back", placement: .topBarLeading) { BarProbeBack(tab: tab) }
                    }
                    if showsBack, showsForward, BarProbe.current != .trailing {
                        ToolbarSpacer(.fixed, placement: .topBarLeading)
                    }
                    if showsForward {
                        ToolbarItem(id: "forward", placement: placement) {
                            ForwardButton(tab: tab, page: next)
                        }
                    }
                }
                .background { BarProbeSpy() }
        } else {
            content
        }
    }
}

private struct BarProbeBack: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.tabBackTransition) private var backTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tab: AppTab

    var body: some View {
        let target = navigator.backTarget(for: tab)
        Button {
            if let backTransition {
                backTransition.perform(reduceMotion: reduceMotion) { navigator.goBack(from: tab) }
            } else {
                navigator.goBack(from: tab)
            }
        } label: {
            Image(systemName: "chevron.backward")
                .fontWeight(.semibold)
        }
        .tint(.primary)
        .disabled(target == nil)
        .accessibilityLabel(target?.page?.backTitle(in: model.library) ?? target?.tab.title ?? L("Back"))
        .accessibilityIdentifier("place-back")
    }
}

private struct BarProbeSpy: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> BarProbeController { BarProbeController() }

    func updateUIViewController(_ controller: BarProbeController, context: Context) {
        controller.read("update")
    }
}

private final class BarProbeController: UIViewController {
    private static var lines: [String] = []
    private static let element: UIView = {
        let view = UIView(frame: CGRect(origin: .zero, size: CGSize(width: 1, height: 1)))
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "bar-probe"
        return view
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        read("willAppear")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        read("didAppear")
    }

    /// The preceding navigation item supplies the system Back on the next page.
    private func matchBack(_ item: UINavigationItem) {
        let back = item.backBarButtonItem ?? UIBarButtonItem(title: nil, style: .plain, target: nil, action: nil)
        if back.identifier != "back" {
            back.identifier = "back"
            item.backButtonDisplayMode = .minimal
            item.backBarButtonItem = back
        }
    }

    func read(_ event: String) {
        var controller: UIViewController? = self
        while let here = controller, !(here.parent is UINavigationController) { controller = here.parent }
        guard let page = controller else { return }
        let item = page.navigationItem
        if BarProbe.current == .rootMatch {
            matchBack(item)
            if let previous = page.navigationController?.navigationBar.backItem {
                matchBack(previous)
            }
        }
        let leading = item.leadingItemGroups.flatMap(\.barButtonItems).map { $0.identifier ?? "none" }
        let trailing = item.trailingItemGroups.flatMap(\.barButtonItems).map { $0.identifier ?? "none" }
        let back = page.navigationController?.navigationBar.backItem?.backBarButtonItem?.identifier ?? "none"
        Self.lines = Array(Self.lines.suffix(7)) + [
            "\(event) \(item.title ?? "no title"): leading \(leading), trailing \(trailing), system back \(back)"
        ]
        Self.element.accessibilityValue = Self.lines.joined(separator: "\n")
        if let window = view.window, Self.element.superview !== window { window.addSubview(Self.element) }
    }
}

/// A plain navigation stack, with the same system Back as any SwiftUI app.
struct BarProbeControl: View {
    var body: some View {
        NavigationStack {
            List {
                NavigationLink(value: 1) { Text(verbatim: "First") }
                    .accessibilityIdentifier("control-first")
            }
            .navigationTitle(Text(verbatim: "Root"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Int.self) { depth in
                List {
                    if depth == 1 {
                        NavigationLink(value: 2) { Text(verbatim: "Second") }
                            .accessibilityIdentifier("control-second")
                    }
                }
                .navigationTitle(Text(verbatim: depth == 1 ? "First" : "Second"))
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}
