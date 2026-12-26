import SwiftUI
import TipKit
import UIKit

extension EnvironmentValues {
    /// False on a page that lies behind another page, another place or the player. Only the front page shows its tip.
    @Entry var isFrontPage = true
    /// The control of the page that has a tip of its own. The back button tip then waits for another page.
    @Entry var pageTip: TipControl? = nil
}

extension View {
    /// Marks a control of a page. `part` is the part of the view that the tip points at; nil is the whole view.
    /// A nil control takes no tip, such as every row after the first.
    func tip(_ control: TipControl?, at part: CGRect? = nil, when isOffered: Bool = true) -> some View {
        modifier(PageTipAnchor(control: isOffered ? control : nil, part: part))
    }

    /// Marks a control that never scrolls. The tip stands at `edge` of the view, or of `part`.
    func barTip(_ control: TipControl, edge: Edge, at part: CGRect? = nil, when isOffered: Bool = true) -> some View {
        modifier(BarTipAnchor(control: isOffered ? control : nil, edge: edge, part: part))
    }

    /// Marks the first trailing button of the toolbar, from the page below it. The tip stands under the button.
    /// The page presents it: iOS lets a popover of a toolbar button grow out of the button and cover it.
    func toolbarTip(_ control: TipControl, when isOffered: Bool = true) -> some View {
        modifier(ToolbarTipAnchor(control: isOffered ? control : nil))
    }
}

/// Offers a control that is always in full view on its page.
private struct TipOffer: ViewModifier {
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.isFrontPage) private var isFrontPage
    /// Nil while the control is away or in use.
    let control: TipControl?
    let edge: Edge
    let anchor: UUID

    private struct Report: Equatable {
        var control: TipControl?
        var edge: Edge
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: Report(control: isFrontPage ? control : nil, edge: edge), initial: true) { _, report in
                send(report)
            }
            .onAppear { send(Report(control: isFrontPage ? control : nil, edge: edge)) }
            .onDisappear { model?.tips.withdraw(anchor) }
    }

    private func send(_ report: Report) {
        if let control = report.control {
            model?.tips.offer(control, from: anchor, at: .bar(report.edge))
        } else {
            model?.tips.withdraw(anchor)
        }
    }
}

private struct BarTipAnchor: ViewModifier {
    let control: TipControl?
    let edge: Edge
    let part: CGRect?
    @State private var anchor = UUID()

    func body(content: Content) -> some View {
        content
            .modifier(TipOffer(control: control, edge: edge, anchor: anchor))
            .modifier(TipPopover(anchor: anchor, part: part))
    }
}

private struct ToolbarTipAnchor: ViewModifier {
    @Environment(AppModel.self) private var model: AppModel?
    let control: TipControl?
    @State private var anchor = UUID()
    @State private var button = ToolbarButton()

    func body(content: Content) -> some View {
        // The bar does not tell the page when it moves its buttons, so each opening reads the place again.
        let _ = model?.tips.open
        content
            .background { ToolbarButtonProbe(button: button).accessibilityHidden(true) }
            .modifier(TipOffer(control: control, edge: .bottom, anchor: anchor))
            .modifier(TipPopover(anchor: anchor, part: button.frame))
    }
}

/// Finds the first trailing button of the navigation bar over a page.
@MainActor
private final class ToolbarButton {
    weak var page: UIView?

    /// In the coordinates of the page. Without a button it is the top edge of the page, below the bar.
    var frame: CGRect {
        guard let page else { return .zero }
        let edge = CGRect(x: 0, y: 0, width: page.bounds.width, height: 0)
        var responder: UIResponder? = page
        while let current = responder, (current as? UIViewController)?.navigationController == nil {
            responder = current.next
        }
        let navigation = (responder as? UIViewController)?.navigationController
        guard let item = navigation?.navigationBar.topItem else { return edge }
        let buttons = item.trailingItemGroups.flatMap(\.barButtonItems) + (item.rightBarButtonItems ?? [])
        return buttons.compactMap { $0.frame(in: page) }.filter { !$0.isEmpty }.min { $0.minX < $1.minX } ?? edge
    }
}

private struct ToolbarButtonProbe: UIViewRepresentable {
    let button: ToolbarButton

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        button.page = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

/// Offers a control with its place on the screen, and offers it again when it moves.
private struct PageTipAnchor: ViewModifier {
    /// The top of a tall control, such as a line of the chart, that the tip points at and keeps free.
    private static let head: CGFloat = 140

    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.isFrontPage) private var isFrontPage
    let control: TipControl?
    let part: CGRect?
    @State private var anchor = UUID()
    @State private var size = CGSize.zero
    @State private var place = Origin()

    /// The view draws nothing from its place on the screen, so a scroll must not redraw it.
    private final class Origin {
        var point = CGPoint.zero
    }

    private struct Report: Equatable {
        var control: TipControl?
        var target: CGRect
    }

    private var target: CGRect {
        let whole = part ?? CGRect(origin: .zero, size: size)
        return CGRect(x: whole.minX, y: whole.minY, width: whole.width, height: min(whole.height, Self.head))
    }

    private var report: Report { Report(control: isFrontPage ? control : nil, target: target) }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: { frame in
                place.point = frame.origin
                if size != frame.size { size = frame.size }
                send(report)
            }
            .onChange(of: report, initial: true) { _, report in send(report) }
            .onAppear { send(report) }
            .onDisappear { model?.tips.withdraw(anchor) }
            .modifier(TipPopover(anchor: anchor, part: target))
    }

    private func send(_ report: Report) {
        if let control = report.control {
            let frame = report.target.offsetBy(dx: place.point.x, dy: place.point.y)
            model?.tips.offer(control, from: anchor, at: .page(frame))
        } else {
            model?.tips.withdraw(anchor)
        }
    }
}

/// The system popover with an arrow. The page behind it waits: the first tap outside closes it and does nothing else.
private struct TipPopover: ViewModifier {
    @Environment(AppModel.self) private var model: AppModel?
    let anchor: UUID
    let part: CGRect?

    private var source: Anchor<CGRect>.Source {
        guard let part else { return .bounds }
        return .rect(part)
    }

    func body(content: Content) -> some View {
        let tips = model?.tips
        let open = tips?.open.flatMap { $0.anchor == anchor ? $0 : nil }
        let shown = open?.tip
        content.popover(
            item: Binding(get: { shown }, set: { if $0 == nil { tips?.close(anchor) } }),
            attachmentAnchor: .rect(source),
            arrowEdge: open?.arrowEdge
        ) { tip in
            TipBubble(tip: tip) { tips?.close(anchor) }
                // An iPhone turns a popover into a sheet without it.
                .presentationCompactAdaptation(.popover)
                // The arrow and the rim lie outside the content. Without it they show as clear glass.
                .presentationBackground(Palette.accentFill)
        }
    }
}

/// The content of a tip: the title, the text and the close button on the accent.
private struct TipBubble: View {
    private static let width: CGFloat = 350
    /// The bubble with its arrow fits beside the timeline on the narrowest iPhone.
    private static let widthBesideTimeline: CGFloat = 320

    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    let tip: ControlTip
    let close: () -> Void

    var body: some View {
        // The system gives the bubble the room beside its control. A text that needs more scrolls.
        ViewThatFits(in: .vertical) {
            content(words: words)
            content(words: ScrollView { words })
        }
        .background {
            // iOS can ignore the presentation background of a popover, so the content brings its own tint.
            Rectangle()
                .fill(Palette.accentFill)
                .opacity(contrast == .increased || isOpaque ? 1 : Layout.tipTint)
                .padding(-Space.xxl.points)
                .accessibilityHidden(true)
        }
        .accessibilityAction(.escape, close)
    }

    private func content(words: some View) -> some View {
        Group {
            if textSize.isAccessibilitySize {
                // The text takes the whole width, so that no word breaks.
                VStack(alignment: .trailing, spacing: Layout.tipGap) {
                    closeButton
                    words
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Layout.tipGap) {
                    words
                    closeButton
                }
            }
        }
        .foregroundStyle(Palette.onAccent)
        .padding(Layout.tipPadding)
        .frame(idealWidth: width, maxWidth: width)
    }

    private var width: CGFloat { tip.control == .timeline ? Self.widthBesideTimeline : Self.width }

    private var words: some View {
        VStack(alignment: .leading, spacing: Layout.tipLineGap) {
            Text(LocalizedStringKey(tip.title))
                .typeStyle(.headline)
            Text(LocalizedStringKey(tip.text))
                .typeStyle(.subheadline)
        }
        .multilineTextAlignment(.leading)
        .keepsEveryLine()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tip-\(tip.id)")
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .typeStyle(.footnote)
                // The specimen stops the growth of the cross at 24 points, which it reaches here.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                // The cross is small. Its touch area is that of a system button and takes no room.
                .padding(Space.l.points)
                .contentShape(.rect)
                .padding(-Space.l.points)
        }
        .buttonStyle(FlatPress())
        .accessibilityLabel("Close Tip")
        .accessibilityIdentifier("tip-close")
    }
}

/// Settings: every tip comes again, the one of the back button too.
struct ShowTipsAgainButton: View {
    @Environment(AppModel.self) private var model
    @AppStorage(BackTip.shownKey) private var backTipShown = false

    var body: some View {
        Button {
            backTipShown = false
            Task { await BackTip().resetEligibility() }
            model.tips.showAgain()
        } label: {
            InkLabel("Show Tips Again", systemImage: "lightbulb")
        }
        // Off means that every tip is still to come.
        .disabled(!model.tips.hasShown && !backTipShown)
        .accessibilityIdentifier("show-tips-again")
    }
}

/// What the system presents over the app: a sheet, an alert, a dialog or a popover.
@MainActor
enum SystemPresentation {
    static var isUp: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
            .contains(where: presents)
    }

    private static func presents(_ controller: UIViewController) -> Bool {
        controller.presentedViewController != nil || controller.children.contains(where: presents)
    }
}
