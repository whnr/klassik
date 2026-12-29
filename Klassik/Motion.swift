import SwiftUI
import UIKit

/// How a movement takes over the speed of a finger, in SwiftUI and in UIKit.
///
/// iOS can carry the speed on by itself (`Transaction.tracksVelocity`), but it does not limit it. A fast throw then
/// passes the rest point, and a gap shows at the edge of the screen.
extension Motion {
    /// The start speed of a spring that goes from one place to another, as the ways that it covers in a second.
    /// Speeds are in points per second. The limit is the highest speed at which this spring does not pass its end.
    static func startSpeed(_ speed: CGFloat, from: CGFloat, to: CGFloat) -> Double {
        let way = to - from
        // A way that nobody sees would turn each speed into a huge one.
        guard abs(way) >= 0.5 else { return 0 }
        return min(Double(speed / way), 2 * .pi / spring.duration)
    }

    /// The animation of a movement that a finger starts. It goes on at the speed of the finger.
    func animation(from: CGFloat, to: CGFloat, speed: CGFloat, reduceMotion: Bool) -> Animation {
        reduceMotion
            ? animation(reduceMotion: true)
            : .interpolatingSpring(Self.spring, initialVelocity: Self.startSpeed(speed, from: from, to: to))
    }

    /// Runs the changes of UIKit views. Without a speed they start at rest. A touch during the motion reaches them.
    @MainActor func animate(
        from: CGFloat = 0, to: CGFloat = 0, speed: CGFloat = 0, reduceMotion: Bool, changes: @escaping () -> Void,
        completion: @escaping () -> Void
    ) {
        if reduceMotion {
            UIView.animate(
                withDuration: Self.reducedDuration, delay: 0,
                options: [.curveLinear, .beginFromCurrentState, .allowUserInteraction],
                animations: changes, completion: { _ in completion() })
        } else {
            UIView.animate(
                springDuration: Self.spring.duration, bounce: Self.spring.bounce,
                initialSpringVelocity: Self.startSpeed(speed, from: from, to: to),
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: changes, completion: { _ in completion() })
        }
    }

    /// The most rows that a glide passes. A list builds every row on the way. At its fastest the spring covers a
    /// thirteenth of the way in one frame at 60 Hz, so 50 rows are about four new rows in a frame.
    static let glideRows = 50

    static func glides(passing rows: Int) -> Bool { rows <= glideRows }

    /// Glides a scroll view to a near place and goes to a far one at once. A list that can be long says how many rows
    /// it passes. A scroll cannot cross-fade, so Reduce Motion goes to each place at once.
    @MainActor static func scroll(passing rows: Int = 0, reduceMotion: Bool, _ move: () -> Void) {
        if reduceMotion || !glides(passing: rows) {
            move()
        } else {
            withAnimation(Motion.glide.animation(reduceMotion: false), move)
        }
    }
}

/// The speed limit of a list that unfolds. The spring alone covers a long way in the time of a short one, so many rows
/// would appear at once.
extension Motion {
    /// The spring reaches its limit on a way of this many rows. Each longer way runs at the limit and then slows down
    /// as this one does.
    static let openRows = 2

    /// The highest speed of the spring on a way that it starts at rest, in points per second. A spring without bounce
    /// has it after `duration / 2π`.
    static func topSpeed(over way: CGFloat) -> CGFloat {
        way * CGFloat(2 * .pi / spring.duration / M_E)
    }
}

/// The two places where a sheet rests.
enum SheetEnd {
    case up
    case down
}

/// A finger that pulled a full-screen view down and lifted.
struct PullLift: Equatable {
    /// How far the view stands below its place, in points.
    let pull: CGFloat
    /// Points per second, downwards.
    let speed: CGFloat

    init(pull: CGFloat = 0, speed: CGFloat = 0) {
        self.pull = max(0, pull)
        self.speed = speed
    }

    /// A long pull closes the view, and so does a fling that would carry it past `fling` points. A finger that moves
    /// up again as it lifts keeps the view.
    func leaves(fling: CGFloat) -> Bool {
        // A fling carries a view for a quarter of a second.
        pull > 0 && speed > -100 && (pull > 120 || pull + speed / 4 > fling)
    }

    /// The end that a sheet goes to. `travel` is the way of the finger since it took the sheet. A finger that only
    /// touched a moving sheet changes nothing: the sheet goes on to where it was `heading`.
    func end(travel: CGFloat, heading: SheetEnd, fling: CGFloat) -> SheetEnd {
        if abs(travel) < 10, abs(speed) < 100 { return heading }
        return leaves(fling: fling) ? .down : .up
    }
}

/// Runs a change with no animation, also inside a swipe action or a button that animates.
@MainActor func withoutAnimation<Result>(_ change: () -> Result) -> Result {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    return withTransaction(transaction, change)
}
