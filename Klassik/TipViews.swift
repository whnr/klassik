import SwiftUI
import UIKit

extension EnvironmentValues {
    /// False on a page that lies behind another page, another place or the player. Only the front page shows its tip.
    @Entry var isFrontPage = true
}

extension View {
    /// Marks a control of a page. `part` is the part of the view that the tip points at; nil is the whole view.
    /// A nil control takes no tip, such as every row after the first.
    func tip(
        _ control: TipControl?, at part: CGRect? = nil, when isOffered: Bool = true, aboveLimit: CGFloat? = nil
    ) -> some View {
        modifier(PageTipAnchor(control: isOffered ? control : nil, part: part, aboveLimit: aboveLimit))
    }

    /// Marks a control that never scrolls. The tip stands at `edge` of the view, or of `part`.
    func barTip(_ control: TipControl, edge: Edge, at part: CGRect? = nil, when isOffered: Bool = true) -> some View {
        modifier(BarTipAnchor(control: isOffered ? control : nil, edge: edge, part: part))
    }

    /// Marks a toolbar button from the page below it. A popover of the button itself can cover that button.
    /// Back waits until the tip of the page, if any, has shown.
    func toolbarTip(
        _ control: TipControl, beside pageControl: TipControl? = nil, when isOffered: Bool = true
    ) -> some View {
        modifier(ToolbarTipAnchor(control: control, pageControl: pageControl, isOffered: isOffered))
    }
}

private struct BarTipAnchor: ViewModifier {
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.isFrontPage) private var isFrontPage
    let control: TipControl?
    let edge: Edge
    let part: CGRect?
    @State private var anchor = UUID()
    @State private var frame = CGRect.zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                frame = $0
            }
            .onChange(of: position, initial: true) { _, position in send(position) }
            .onChange(of: isFrontPage ? control : nil) { _, _ in send(position) }
            .onAppear { send(position) }
            .onDisappear { model?.tips.withdraw(anchor) }
            .modifier(TipPopover(anchor: anchor, part: part))
    }

    private var position: TipPosition {
        let target = part?.offsetBy(dx: frame.minX, dy: frame.minY) ?? frame
        return .bar(edge, frame: target)
    }

    private func send(_ position: TipPosition) {
        if isFrontPage, let control, !frame.isEmpty {
            model?.tips.offer(control, from: anchor, at: position)
        } else {
            model?.tips.withdraw(anchor)
        }
    }
}

private struct ToolbarTipAnchor: ViewModifier {
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.isFrontPage) private var isFrontPage
    let control: TipControl
    let pageControl: TipControl?
    let isOffered: Bool
    @State private var anchor = UUID()
    @State private var button = ToolbarButton()
    @State private var frame: CGRect?

    func body(content: Content) -> some View {
        content
            .background { ToolbarButtonProbe(button: button).accessibilityHidden(true) }
            .task(id: isFrontPage && isOffered) {
                guard isFrontPage, isOffered else {
                    withdraw()
                    return
                }
                // UIKit does not report changes to the bar button frame to the SwiftUI page.
                while !Task.isCancelled {
                    // The coordinator also covers the popover's own presentation.
                    // Keep the source during that transition, while the page is still in front.
                    let backIsOpen = control == .back && model?.tips.open?.anchor == anchor
                    let measured = control == .back ? button.backFrame(whileOpen: backIsOpen) : button.frame
                    if frame != measured { frame = measured }
                    let global = measured.flatMap { frame in button.page?.convert(frame, to: nil) }
                    if control == .back {
                        model?.tips.offerBack(from: anchor, beside: pageControl, frame: global)
                    } else if let global {
                        model?.tips.offer(control, from: anchor, at: .bar(.bottom, frame: global))
                    } else {
                        withdraw()
                    }
                    do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                }
            }
            .onDisappear { withdraw() }
            .modifier(TipPopover(anchor: anchor, part: frame))
    }

    private func withdraw() {
        if control == .back {
            model?.tips.withdrawBack(anchor)
        } else {
            model?.tips.withdraw(anchor)
        }
    }
}

/// Finds the navigation bar over a page.
@MainActor
private final class ToolbarButton {
    weak var page: UIView?

    private var navigationController: UINavigationController? {
        guard let page, page.window != nil else { return nil }
        var responder: UIResponder? = page
        while let current = responder, (current as? UIViewController)?.navigationController == nil {
            responder = current.next
        }
        return (responder as? UIViewController)?.navigationController
    }

    var navigationBar: UINavigationBar? { navigationController?.navigationBar }

    /// The first trailing button, in the coordinates of the page.
    var frame: CGRect? {
        guard let page, let item = navigationBar?.topItem else { return nil }
        let buttons = item.trailingItemGroups.flatMap(\.barButtonItems) + (item.rightBarButtonItems ?? [])
        return buttons.compactMap { $0.frame(in: page) }.filter { !$0.isEmpty }.min { $0.minX < $1.minX }
    }

    /// UIKit does not expose the native Back button's frame. The walk checks this estimate against BackButton.
    func backFrame(whileOpen: Bool) -> CGRect? {
        guard let page, let window = page.window, let bar = navigationBar,
            whileOpen || navigationController?.transitionCoordinator == nil,
            bar.window === window, !bar.isHidden, bar.backItem != nil, bar.topItem?.hidesBackButton == false,
            bar.effectiveUserInterfaceLayoutDirection == .leftToRight,
            window.bounds.width < window.bounds.height,
            let frame = BackTipPlace.frame(in: bar.bounds, margins: bar.layoutMargins)
        else { return nil }
        return bar.convert(frame, to: page)
    }
}

enum BackTipPlace {
    /// Back stands at the leading margin. The source reaches the bottom of the bar to keep both buttons clear.
    static func frame(in bar: CGRect, margins: UIEdgeInsets) -> CGRect? {
        let width = Measure.hitTarget
        guard bar.width.isFinite, bar.height.isFinite, bar.minX.isFinite, bar.minY.isFinite,
            bar.height >= width, bar.width >= width + width,
            margins.left >= 0, margins.left <= width, margins.right >= 0, margins.right <= width
        else { return nil }
        let frame = CGRect(x: bar.minX + margins.left, y: bar.minY, width: width, height: bar.height)
        return bar.contains(frame) ? frame : nil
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
    /// The top of a long row that the tip points at and keeps free.
    private static let head: CGFloat = 140

    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.isFrontPage) private var isFrontPage
    let control: TipControl?
    let part: CGRect?
    let aboveLimit: CGFloat?
    @State private var anchor = UUID()
    @State private var size = CGSize.zero
    @State private var place = Origin()
    @State private var button = ToolbarButton()

    /// The view draws nothing from its place on the screen, so a scroll must not redraw it.
    private final class Origin {
        var point: CGPoint?
        var viewport: CGRect?
    }

    private struct Report: Equatable {
        var control: TipControl?
        var target: CGRect
        var aboveLimit: CGFloat?
    }

    private var target: CGRect {
        let whole = part ?? CGRect(origin: .zero, size: size)
        if control == .composerLine { return whole }
        return CGRect(x: whole.minX, y: whole.minY, width: whole.width, height: min(whole.height, Self.head))
    }

    private var report: Report {
        Report(control: isFrontPage ? control : nil, target: target, aboveLimit: aboveLimit)
    }

    private struct Geometry: Equatable, Sendable {
        let frame: CGRect
        let viewport: CGRect?
    }

    func body(content: Content) -> some View {
        content
            .background { ToolbarButtonProbe(button: button).accessibilityHidden(true) }
            .onGeometryChange(for: Geometry.self) {
                let frame = $0.frame(in: .scrollView)
                let viewport = $0.bounds(of: .scrollView).map {
                    CGRect(x: -frame.minX, y: -frame.minY, width: $0.width, height: $0.height)
                }
                return Geometry(frame: $0.frame(in: .global), viewport: viewport)
            } action: { geometry in
                place.point = geometry.frame.origin
                place.viewport = geometry.viewport
                if size != geometry.frame.size { size = geometry.frame.size }
                send(report)
            }
            .onChange(of: report, initial: true) { _, report in send(report) }
            .onAppear { send(report) }
            .onDisappear { model?.tips.withdraw(anchor) }
            .modifier(TipPopover(anchor: anchor, part: target))
    }

    private func send(_ report: Report) {
        if let control = report.control, let point = place.point,
            place.viewport?.contains(report.target) ?? true
        {
            let frame = report.target.offsetBy(dx: point.x, dy: point.y)
            let limit = control == .composerLine ? point.y : report.aboveLimit
            // The navigation bar holds Back and Forward. An upper popover needs room below both.
            let barBottom = button.navigationBar.map { $0.convert($0.bounds, to: nil).maxY }
            let top = [limit, barBottom].compactMap { $0 }.max()
            model?.tips.offer(control, from: anchor, at: .page(frame, aboveLimit: top))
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
            TipBubble(
                tip: tip, height: open?.height ?? .infinity, availableWidth: open?.width ?? .infinity,
                backFrame: open?.backFrame
            ) { tips?.close(anchor) }
            // An iPhone turns a popover into a sheet without it.
            .presentationCompactAdaptation(.popover)
        }
    }
}

/// The content of a tip. The presentation draws its own glass, corners and arrow.
private struct TipBubble: View {
    private static let width: CGFloat = 350
    /// The bubble with its arrow fits beside the timeline on the narrowest iPhone.
    private static let widthBesideTimeline: CGFloat = 320

    @Environment(\.dynamicTypeSize) private var textSize
    let tip: ControlTip
    let height: CGFloat
    let availableWidth: CGFloat
    let backFrame: CGRect?
    let close: () -> Void

    var body: some View {
        // The system gives the bubble the room beside its control. A text that needs more scrolls.
        content(words: fittingWords)
            .frame(maxHeight: height)
            .accessibilityAction(.escape, close)
    }

    private var fittingWords: some View {
        ViewThatFits(in: .vertical) {
            words
            ScrollView {
                words.padding(.bottom, Layout.tipPadding)
            }
            // The words scroll out at the edge of the bubble, not at its padding.
            .padding(.bottom, -Layout.tipPadding)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tip-words")
        }
    }

    private func content(words: some View) -> some View {
        Group {
            if textSize.isAccessibilitySize {
                // The text takes the whole width, so that no word breaks.
                VStack(alignment: .trailing, spacing: Layout.tipGap) {
                    closeButton
                    words.accessibilitySortPriority(1)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Layout.tipGap) {
                    words.accessibilitySortPriority(1)
                    closeButton
                }
            }
        }
        .foregroundStyle(.primary)
        .padding(Layout.tipPadding)
        .frame(idealWidth: width, maxWidth: width)
    }

    private var width: CGFloat {
        min(availableWidth, tip.control == .timeline ? Self.widthBesideTimeline : Self.width)
    }

    @ViewBuilder private var words: some View {
        let content = VStack(alignment: .leading, spacing: Layout.tipLineGap) {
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
        if let backFrame, ProcessInfo.processInfo.arguments.contains("-showTips") {
            // The walk compares the popover source with the native button, whose frame XCTest can read.
            content.accessibilityValue(Text(verbatim: NSCoder.string(for: backFrame)))
        } else {
            content
        }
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

    var body: some View {
        Button {
            model.tips.showAgain()
        } label: {
            InkLabel("Show Tips Again", systemImage: "lightbulb")
        }
        // Off means that every tip is still to come.
        .disabled(!model.tips.hasShown)
        .accessibilityIdentifier("show-tips-again")
    }
}

/// What the system presents over the app: a sheet, an alert, a dialog or a popover.
@MainActor
enum SystemPresentation {
    static var isUp: Bool { hasPresentation(ignoringTip: false) }

    /// Tips are the only popovers on iPhone. A presentation above a tip still holds the page.
    static var isOtherUp: Bool { hasPresentation(ignoringTip: true) }

    private static func hasPresentation(ignoringTip: Bool) -> Bool {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
            .contains { presents($0, ignoringTip: ignoringTip) }
    }

    private static func presents(_ controller: UIViewController, ignoringTip: Bool) -> Bool {
        if let presented = controller.presentedViewController {
            if !ignoringTip { return true }
            if presented.modalPresentationStyle != .popover, presented.popoverPresentationController == nil {
                return true
            }
            if presents(presented, ignoringTip: false) { return true }
        }
        return controller.children.contains { presents($0, ignoringTip: ignoringTip) }
    }
}
