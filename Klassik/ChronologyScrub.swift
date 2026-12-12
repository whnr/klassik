import CoreGraphics
import Foundation

/// A sideways scrub over the Chronology chart. The lane under the finger stays picked until the touch ends. A lift
/// moves the chart to that lane. A cancelled touch, such as one that Notification Center takes, only ends the scrub.
struct ChronologyScrub: Equatable {
    struct Pick: Equatable {
        var location: CGPoint
        var lane: Int?
    }

    private(set) var pick: Pick?
    private var lifted = Date.distantPast

    mutating func drag(to location: CGPoint, lane: Int?) {
        pick = Pick(location: location, lane: lane)
    }

    /// The finger lifted. Returns the lane to move to, or nil when no scrub ran.
    mutating func lift(at now: Date = .now) -> Int? {
        guard let pick else { return nil }
        self.pick = nil
        lifted = now
        return pick.lane
    }

    /// The touch ended without a lift. The scrub moves nowhere.
    mutating func cancel() { pick = nil }

    /// A finger that lifts after a scrub must not also tap a row.
    func tapIsLive(at now: Date = .now) -> Bool {
        pick == nil && now.timeIntervalSince(lifted) > Chronology.Chart.tapAfterScrub
    }
}
