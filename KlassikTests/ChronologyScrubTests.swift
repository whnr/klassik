import CoreGraphics
import Foundation
import Testing

@testable import Klassik

/// A sideways scrub over the Chronology chart picks a lane, and the touch always ends it.
struct ChronologyScrubTests {
    private let point = CGPoint(x: 120, y: 300)
    private let lift = Date(timeIntervalSinceReferenceDate: 1000)

    @Test func aLiftMovesToThePickedLane() {
        var scrub = ChronologyScrub()
        scrub.drag(to: point, lane: 2)
        #expect(scrub.pick?.lane == 2)
        #expect(scrub.lift(at: lift) == 2)
        #expect(scrub.pick == nil)
    }

    @Test func aTapRightAfterALiftDoesNothing() {
        var scrub = ChronologyScrub()
        scrub.drag(to: point, lane: 2)
        _ = scrub.lift(at: lift)
        #expect(!scrub.tapIsLive(at: lift.addingTimeInterval(Chronology.Chart.tapAfterScrub / 2)))
        #expect(scrub.tapIsLive(at: lift.addingTimeInterval(Chronology.Chart.tapAfterScrub * 2)))
    }

    /// Notification Center cancels the touch, and a cancelled touch never lifts.
    @Test func aCancelledScrubLeavesNoPickAndTapsWork() {
        var scrub = ChronologyScrub()
        scrub.drag(to: point, lane: 1)
        scrub.cancel()
        #expect(scrub.pick == nil)
        #expect(scrub.tapIsLive(at: lift))
        #expect(scrub.lift(at: lift) == nil)
    }
}
