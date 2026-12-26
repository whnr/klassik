import CoreGraphics
import Foundation

/// A sideways scrub over the Chronology chart. The chart stands still, and the way of the finger picks a line, until
/// the touch ends. A lift moves the chart to that line. A cancelled touch, such as one that Notification Center takes,
/// only ends the scrub.
struct ChronologyScrub: Equatable {
    /// The lane of the picked line.
    private(set) var lane: Int?
    /// Where the chart stands under the finger.
    private(set) var held: ChronologyCamera?
    /// How often a finger stopped a moving chart. The picture takes it as its identity: a value that changes without an
    /// animation does not end the one that runs, a new view does.
    private(set) var catches = 0
    private var reach: ChronologyReach?
    private var lifted = Date.distantPast

    var isRunning: Bool { reach != nil }

    mutating func begin(_ reach: ChronologyReach, at camera: ChronologyCamera, moving: Bool) {
        self.reach = reach
        held = camera
        if moving { catches += 1 }
    }

    /// The finger is this far to the right of where it went down.
    mutating func drag(by travel: CGFloat) { lane = reach?.lane(after: travel) }

    /// The finger lifted. Returns the lane to move to, or nil when no scrub ran.
    mutating func lift(at now: Date = .now) -> Int? {
        guard isRunning else { return nil }
        defer { cancel() }
        lifted = now
        return lane
    }

    /// The touch ended without a lift. The scrub moves nowhere.
    mutating func cancel() {
        reach = nil
        lane = nil
        held = nil
    }

    /// A finger that lifts after a scrub must not also tap a row.
    func tapIsLive(at now: Date = .now) -> Bool {
        !isRunning && now.timeIntervalSince(lifted) > Chronology.Chart.tapAfterScrub
    }
}
