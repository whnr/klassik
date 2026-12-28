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
/// interrupted motion or a layout pass cannot leave the player between them. A system sheet would cover the tab bar,
/// the timeline and the mini player, which stay above the player.
final class PlayerSheet: UIView, UIGestureRecognizerDelegate {
    /// A fling that would carry the player this far closes it.
    private static let closingFling = 240.0

    /// The finger sent the player to the other end.
    var turned: ((SheetEnd) -> Void)?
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

    /// Moves the player to an end. Nothing happens when it is there or on its way.
    func show(_ end: SheetEnd) {
        guard end != heading else { return }
        heading = end
        if place == .held {
            place = .moving
            // The finger loses the player.
            pan.isEnabled = false
            pan.isEnabled = true
        }
        settle(speed: 0, fades: reducesMotion())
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

    private func settle(speed: CGFloat, fades: Bool) {
        let from = offset
        let to = rest(of: heading)
        let rises = heading == .up
        motions += 1
        let motion = motions
        if fades, rises {
            if place == .down { panel.alpha = 0 }
            put(at: 0)
        }
        place = .moving
        isFading = fades
        round(!(fades && rises))
        Motion.rise.animate(from: from, to: to, speed: speed, reduceMotion: reducesMotion()) {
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
        round(false)
        place = heading == .up ? .up : .down
        // A tip needs the place of its control on the screen, which SwiftUI reads in a layout pass.
        content.setNeedsLayout()
    }

    // MARK: Finger

    /// Stops the player where the screen shows it and gives it to the finger.
    func grab() {
        grabbedAt = offset
        motions += 1
        panel.layer.removeAllAnimations()
        panel.alpha = 1
        isFading = false
        place = .held
        round(true)
        put(at: grabbedAt)
    }

    /// `travel` is the way of the finger since the grab.
    func pull(by travel: CGFloat) {
        guard place == .held else { return }
        put(at: max(0, grabbedAt + travel))
    }

    func letGo(speed: CGFloat, travel: CGFloat) {
        guard place == .held else { return }
        let end = PullLift(pull: offset, speed: speed).end(
            travel: travel, heading: heading, fling: Self.closingFling)
        let turns = end != heading
        heading = end
        settle(speed: speed, fades: reducesMotion() && end == .down)
        guard turns else { return }
        // The render server must have the motion before the change of the pages can block the main thread.
        CATransaction.flush()
        turned?(end)
    }

    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            // A moving player goes on from where it is. From rest, the way counts from the first touch.
            if place == .moving { pan.setTranslation(.zero, in: self) }
            grab()
            pull(by: pan.translation(in: self).y)
        case .changed:
            pull(by: pan.translation(in: self).y)
        case .ended:
            let travel = pan.translation(in: self).y
            pull(by: travel)
            letGo(speed: pan.velocity(in: self).y, travel: travel)
        case .cancelled, .failed:
            letGo(speed: 0, travel: 0)
        default:
            break
        }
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
            return catches ? self : super.hitTest(point, with: event)
        }
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard recognizer === pan, !catches else { return true }
        // The velocity can be zero at the first callback, and a refusal holds for the whole touch. The translation is
        // the settled distance, so the velocity decides only while the translation is zero.
        let translation = pan.translation(in: self)
        let move = translation == .zero ? pan.velocity(in: self) : translation
        return move.y > 0 && abs(move.y) > abs(move.x) && isAtTop(pan.location(in: self))
    }

    /// The scroll of the page waits until this pan refuses the touch, so a pull at the top moves the player.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        guard let scroll = other.view as? UIScrollView else { return false }
        return scroll.panGestureRecognizer === other && scroll.isDescendant(of: panel)
    }

    /// True when nothing under the point can scroll further down.
    func isAtTop(_ point: CGPoint) -> Bool { isAtTop(point, in: panel) }

    private func isAtTop(_ point: CGPoint, in view: UIView) -> Bool {
        guard !view.isHidden, view.bounds.contains(convert(point, to: view)) else { return true }
        if let scroll = view as? UIScrollView, scroll.contentOffset.y > 1 - scroll.adjustedContentInset.top {
            return false
        }
        return view.subviews.allSatisfy { isAtTop(point, in: $0) }
    }
}

/// Begins with the touch when the player moves, so that a finger stops it at once.
private final class SheetPan: UIPanGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if state == .possible, (view as? PlayerSheet)?.catches == true { state = .began }
    }
}
