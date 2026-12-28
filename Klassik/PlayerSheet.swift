import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Where the player is. It rests only up or down.
enum PlayerPlace {
    case down
    case moving
    /// A finger holds the player.
    case held
    case up
}

/// Holds the player and moves it between its two ends.
///
/// One transform is the only position. It names an end at all times, except while a finger holds the player, so an
/// interrupted motion or a layout pass cannot leave the player between them. The pan of the player runs beside the
/// scroll of the page, as in a system sheet, and each step of the finger moves one of the two. A system sheet itself
/// would cover the tab bar, the timeline and the mini player, which stay above the player.
final class PlayerSheet: UIView, UIGestureRecognizerDelegate {
    /// A fling that would carry the player this far closes it.
    private static let closingFling = 240.0

    /// The finger sent the player to the other end.
    var turned: ((SheetEnd) -> Void)?
    /// The player is below the screen.
    var left: (() -> Void)?
    /// The corner radius of the display.
    var corner: CGFloat = 0
    let pan: UIPanGestureRecognizer = SheetPan()
    /// The part that moves. This view stays, so it can measure the finger.
    let panel = UIView()
    private(set) var place = PlayerPlace.down {
        didSet {
            // SwiftUI reads the place, and a view update must not change what it reads.
            Task { [weak self] in
                guard let self else { return }
                layout.place = place
            }
        }
    }

    private let content: UIView
    private let layout: PlayerOverlayLayout
    private let reducesMotion: @MainActor () -> Bool
    /// The end where the player rests, or where it goes.
    private var heading = SheetEnd.down
    /// Reduce Motion replaces the movement by a cross-fade.
    private var isFading = false
    private var grabbedAt: CGFloat = 0
    /// The way of the pan at its last step. A reset of the pan itself would lose its speed.
    private var followed: CGFloat = 0
    /// What the finger can scroll.
    private var pages: [UIScrollView] = []
    /// Hold the pages still while the finger moves the player.
    private var pins: [ScrollPin] = []
    /// Counts the motions. The end of a motion that another one replaced must change nothing.
    private var motions = 0

    init(
        content: UIView, layout: PlayerOverlayLayout,
        reducesMotion: @escaping @MainActor () -> Bool = { UIAccessibility.isReduceMotionEnabled }
    ) {
        self.content = content
        self.layout = layout
        self.reducesMotion = reducesMotion
        super.init(frame: .zero)
        panel.layer.cornerCurve = .continuous
        panel.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        panel.addSubview(content)
        addSubview(panel)
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.addTarget(self, action: #selector(drag(_:)))
        addGestureRecognizer(pan)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("The player sheet has no archive") }

    /// How far the player stands below its place on the screen now, also in the middle of a motion.
    var offset: CGFloat {
        let shown = place == .moving ? panel.layer.presentation() : nil
        return shown?.affineTransform().ty ?? panel.transform.ty
    }

    /// Moves the player to an end, also when a finger holds it. Nothing happens when it is there or on its way.
    func show(_ end: SheetEnd) {
        guard end != heading || place == .held else { return }
        heading = end
        if place == .held {
            place = .moving
            // The finger loses the player.
            pan.isEnabled = false
            pan.isEnabled = true
        }
        settle(speed: 0)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard panel.bounds.size != bounds.size else { return }
        panel.bounds = CGRect(origin: .zero, size: bounds.size)
        panel.center = CGPoint(x: bounds.midX, y: bounds.midY)
        content.frame = panel.bounds
        if place != .held { put(at: rest(of: heading)) }
    }

    // MARK: Motion

    private func rest(of end: SheetEnd) -> CGFloat { end == .up ? 0 : bounds.height }

    private func put(at offset: CGFloat) {
        panel.transform = CGAffineTransform(translationX: 0, y: offset)
    }

    /// The display rounds the corners of a player at rest. A radius there would show the page in a screenshot.
    private func round(_ rounds: Bool) {
        panel.layer.cornerRadius = rounds ? corner : 0
        panel.layer.masksToBounds = rounds
    }

    private func settle(speed: CGFloat) {
        let fades = reducesMotion()
        let from = offset
        let to = rest(of: heading)
        let rises = heading == .up
        motions += 1
        let motion = motions
        if fades, rises {
            // The player fades in at its place. A fade that turns round goes on from what shows.
            if !isFading { panel.alpha = 0 }
            put(at: 0)
        }
        for pin in pins { pin.stop() }
        place = .moving
        isFading = fades
        round(!(fades && rises))
        Motion.rise.animate(from: from, to: to, speed: speed, reduceMotion: fades) {
            if fades {
                self.panel.alpha = rises ? 1 : 0
            } else {
                self.panel.alpha = 1
                self.put(at: to)
            }
        } completion: { [weak self] in
            self?.arrived(motion)
        }
    }

    private func arrived(_ motion: Int) {
        guard motion == motions, place == .moving else { return }
        put(at: rest(of: heading))
        panel.alpha = 1
        isFading = false
        stand()
        if place == .down {
            pages = []
            left?()
        }
    }

    private func stand() {
        pins = []
        round(false)
        place = heading == .up ? .up : .down
        // A tip needs the place of its control on the screen, which SwiftUI reads in a layout pass.
        content.setNeedsLayout()
    }

    // MARK: Finger

    /// A finger starts to move here. It stops a moving player where the screen shows it.
    func touch(at point: CGPoint) {
        pages = scrolls(at: point)
        if place == .moving { grab() }
    }

    private func grab() {
        grabbedAt = offset
        motions += 1
        panel.layer.removeAllAnimations()
        panel.alpha = 1
        isFading = false
        place = .held
        round(true)
        put(at: grabbedAt)
        pins = []
        pins = pages.map { ScrollPin($0) }
    }

    /// Takes one step of the finger. The player takes it while it is below its top, and when the page cannot scroll
    /// further down. All other steps scroll the page.
    func pull(by step: CGFloat) {
        switch place {
        case .up where step > 0 && pages.allSatisfy({ $0.isAtTop }):
            grab()
            put(at: step)
        case .held:
            put(at: max(0, offset + step))
            if step < 0, offset == 0 { giveToPage() }
        default:
            break
        }
    }

    /// The player is up and the finger still moves up, so it scrolls the page from here.
    private func giveToPage() {
        let turns = heading != .up
        heading = .up
        stand()
        if turns { turned?(.up) }
    }

    func letGo(speed: CGFloat) {
        guard place == .held else { return }
        let end = PullLift(pull: offset, speed: speed).end(
            travel: offset - grabbedAt, heading: heading, fling: Self.closingFling)
        let turns = end != heading
        heading = end
        settle(speed: speed)
        guard turns else { return }
        // The render server must have the motion before the change of the pages can block the main thread.
        CATransaction.flush()
        turned?(end)
    }

    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        let way = pan.translation(in: self).y
        switch pan.state {
        case .began:
            // A moving player goes on from where it is. From rest, the way counts from the first touch.
            followed = place == .moving ? way : 0
            touch(at: pan.location(in: self))
            pull(by: way - followed)
        case .changed:
            pull(by: way - followed)
        case .ended:
            pull(by: way - followed)
            letGo(speed: pan.velocity(in: self).y)
        case .cancelled, .failed:
            // The system took the finger, so the player goes on to where it was going.
            if place == .held { settle(speed: 0) }
        default:
            break
        }
        followed = way
    }

    /// True while a touch on the player catches it. In the last points of its way up a touch reaches the controls:
    /// they are in their place for the eye.
    fileprivate var catches: Bool {
        place == .moving && !isFading && (heading == .down || offset >= Space.s.points)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        switch place {
        case .down: return nil
        case .up: return super.hitTest(point, with: event)
        case .held: return self
        case .moving:
            if isFading { return heading == .up ? super.hitTest(point, with: event) : nil }
            guard point.y >= offset else { return nil }
            guard catches else { return super.hitTest(point, with: event) }
            // The page gets the touch, not its controls: the same finger can scroll it when the player is up.
            if let page = scrolls(at: point).first { return page }
            return self
        }
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard recognizer === pan, !catches else { return true }
        // The velocity can be zero at the first callback, and a refusal holds for the whole touch. The translation is
        // the settled distance, so the velocity decides only while the translation is zero.
        let translation = pan.translation(in: self)
        let move = translation == .zero ? pan.velocity(in: self) : translation
        return abs(move.y) > abs(move.x)
    }

    /// The page and the player share the finger. Every other recognizer stops when the player takes it.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        guard let scroll = other.view as? UIScrollView else { return false }
        return scroll.panGestureRecognizer === other && scroll.isDescendant(of: panel)
    }

    /// The scroll views under a point of this view, the outer ones first.
    private func scrolls(at point: CGPoint) -> [UIScrollView] {
        // UIKit converts to the end of a motion. The finger is where the screen shows the player.
        scrolls(at: CGPoint(x: point.x, y: point.y - offset), in: panel)
    }

    private func scrolls(at point: CGPoint, in view: UIView) -> [UIScrollView] {
        guard !view.isHidden, view.bounds.contains(panel.convert(point, to: view)) else { return [] }
        let inner = view.subviews.flatMap { scrolls(at: point, in: $0) }
        guard let scroll = view as? UIScrollView else { return inner }
        return [scroll] + inner
    }
}

extension UIScrollView {
    fileprivate var top: CGFloat { -adjustedContentInset.top }

    /// True when a drag down cannot scroll further.
    fileprivate var isAtTop: Bool { contentOffset.y <= top + 1 }
}

/// Keeps a page where it is while the finger moves the player. The scroll view still follows the same finger, so it
/// goes on from here when it gets the finger back.
@MainActor
private final class ScrollPin {
    private let scroll: UIScrollView
    private let observation: NSKeyValueObservation

    init(_ scroll: UIScrollView) {
        self.scroll = scroll
        let place = max(scroll.contentOffset.y, scroll.top)
        scroll.contentOffset.y = place
        // The order of the two recognizers is open. An observer corrects the page before the screen shows it.
        observation = scroll.observe(\.contentOffset) { scroll, _ in
            MainActor.assumeIsolated {
                // The system may round the place, and an exact comparison would then never end.
                if abs(scroll.contentOffset.y - place) > 0.5 { scroll.contentOffset.y = place }
            }
        }
    }

    /// Ends the scroll, so that it does not run on when the finger lifts.
    func stop() {
        let pan = scroll.panGestureRecognizer
        if pan.isEnabled {
            pan.isEnabled = false
            pan.isEnabled = true
        }
        scroll.setContentOffset(scroll.contentOffset, animated: false)
    }
}

/// Begins with the touch when the player moves, so that a finger stops it at once.
private final class SheetPan: UIPanGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if state == .possible, (view as? PlayerSheet)?.catches == true { state = .began }
    }
}
