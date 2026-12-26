import CoreGraphics
import Foundation

/// A sideways scrub over the Chronology chart. The chart stands still, and the way of the finger picks a line, until
/// the touch ends. A lift moves the chart to that line. A cancelled touch, such as one that Notification Center takes,
/// only ends the scrub.
struct ChronologyScrub: Equatable {
    /// The lane of the picked line.
    private(set) var lane: Int?
    /// Where the chart stands under the finger.
    private(set) var held: ChronologyPose?
    /// How often a finger stopped a moving chart. The picture takes it as its identity: a value that changes without an
    /// animation does not end the one that runs, a new view does.
    private(set) var catches = 0
    private var reach: ChronologyReach?
    private var names: [String] = []
    private var lifted = Date.distantPast

    var isRunning: Bool { reach != nil }

    mutating func begin(_ reach: ChronologyReach, names: [String], at pose: ChronologyPose, moving: Bool) {
        self.reach = reach
        self.names = names
        held = pose
        if moving { catches += 1 }
    }

    /// The finger is this far to the right of where it went down.
    mutating func drag(by travel: CGFloat) { lane = reach?.lane(after: travel) }

    /// The finger lifted. A pick is valid only for the ordered composers that the finger saw.
    mutating func lift(names: [String], at now: Date = .now) -> String? {
        guard isRunning else { return nil }
        defer { cancel() }
        lifted = now
        guard names == self.names, let lane, names.indices.contains(lane) else { return nil }
        return names[lane]
    }

    /// The touch ended without a lift. The scrub moves nowhere.
    mutating func cancel() {
        reach = nil
        names = []
        lane = nil
        held = nil
    }

    /// A finger that lifts after a scrub must not also tap a row.
    func tapIsLive(at now: Date = .now) -> Bool {
        !isRunning && now.timeIntervalSince(lifted) > Chronology.Chart.tapAfterScrub
    }
}
