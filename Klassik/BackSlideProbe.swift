import UIKit

/// The walk's view of the cross-tab Back. One accessibility element in the window holds the number and the summary
/// of the last Back. It exists only with the launch argument, so the app that a listener runs has no probe.
@MainActor
final class BackSlideProbe: NSObject {
    static let argument = "-traceBackSlide"
    static let identifier = "back-slide-trace"

    static func make(
        argument: String = BackSlideProbe.argument, identifier: String = BackSlideProbe.identifier
    ) -> BackSlideProbe? {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return nil }
        let probe = BackSlideProbe()
        probe.element.accessibilityIdentifier = identifier
        return probe
    }

    private var trace = BackSlideTrace.replaced
    /// Counts each Back, so the walk can tell a new summary from the one that a Back without a probe call left.
    private var number = 0
    private var link: CADisplayLink?
    private weak var page: UIView?
    private let element: UIView = {
        let view = UIView(frame: CGRect(origin: .zero, size: CGSize(width: 1, height: 1)))
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = BackSlideProbe.identifier
        return view
    }()

    func began(width: CGFloat) {
        trace = BackSlideTrace(width: width)
        number += 1
        publish(in: nil)
    }

    func dragged(to offset: CGFloat) {
        trace.dragged(to: offset)
    }

    /// The settling animation runs in the render server, so each frame reads the page where the screen shows it.
    func settling(_ page: UIView) {
        self.page = page
        link?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(sample))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func sample() {
        guard let layer = page?.layer.presentation() else { return }
        trace.settled(at: layer.affineTransform().tx)
    }

    func ended(completes: Bool, in window: UIWindow?) {
        link?.invalidate()
        link = nil
        trace.ended(completes: completes)
        publish(in: window)
    }

    func replaced(in window: UIWindow?) {
        trace = .replaced
        number += 1
        publish(in: window)
    }

    private func publish(in window: UIWindow?) {
        element.accessibilityValue = "\(number) \(trace.summary)"
        let window =
            window ?? element.window
            ?? UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        if let window, element.superview !== window { window.addSubview(element) }
    }
}
