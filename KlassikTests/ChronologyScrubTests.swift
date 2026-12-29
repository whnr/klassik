import CoreGraphics
import Foundation
import Testing

@testable import Klassik

/// A sideways scrub over the Chronology chart picks a line by the way of the finger, and the touch always ends it.
struct ChronologyScrubTests {
    private let lift = Date(timeIntervalSinceReferenceDate: 1000)
    private let camera = ChronologyCamera(
        firstLane: 60, pitch: 8, left: 52, right: 180, yearZero: -10_800, yearPitch: 6, height: 600)
    private var pose: ChronologyPose {
        ChronologyPose(camera: camera, overview: false, inks: [])
    }

    private let names = (0..<8).map { String($0) }
    private let reach = ChronologyReach(lanes: [3, 4, 5, 6, 7], start: 2, way: 12)

    // MARK: The way of the finger

    @Test func theSameWayPicksEquallyManyLinesOnBothSides() {
        // The first way on each side stays with the line where the drag begins.
        for travel in [0, 11.9, -11.9] as [CGFloat] { #expect(reach.lane(after: travel) == 5) }
        #expect(reach.lane(after: 12) == 6)
        #expect(reach.lane(after: -12) == 4)
        #expect(reach.lane(after: 23.9) == 6)
        #expect(reach.lane(after: -23.9) == 4)
        #expect(reach.lane(after: 24) == 7)
        #expect(reach.lane(after: -24) == 3)
    }

    @Test func aDragEndsAtTheLastLineOnEachSide() {
        #expect(reach.lane(after: 400) == 7)
        #expect(reach.lane(after: -400) == 3)
        // The first composer has no line to the left, the last one none to the right.
        #expect(ChronologyReach(lanes: [0, 1], start: 0, way: 12).lane(after: -40) == 0)
        #expect(ChronologyReach(lanes: [0, 1], start: 1, way: 12).lane(after: 40) == 1)
        #expect(ChronologyReach(lanes: [0], start: 0, way: 12).lane(after: 40) == 0)
        #expect(ChronologyReach(lanes: [], start: 0, way: 12).lane(after: 40) == nil)
    }

    /// A chart without width has all its lines in one place.
    @Test func aChartWithoutWidthKeepsTheLineWhereTheDragBegins() {
        for travel in [0, 40, -40] as [CGFloat] {
            #expect(ChronologyReach(lanes: [0, 1, 2], start: 1, way: 0).lane(after: travel) == 1)
        }
        #expect(ChronologyReach(lanes: [0, 1, 2], start: 1, way: .leastNonzeroMagnitude).lane(after: 40) == 2)
    }

    // MARK: The touch

    @Test func aLiftMovesToThePickedLaneAndLetsTheChartGo() {
        var scrub = ChronologyScrub()
        #expect(!scrub.isRunning)
        scrub.begin(reach, names: names, at: pose, moving: false)
        #expect(scrub.isRunning)
        scrub.drag(by: 13)
        #expect(scrub.lane == 6)
        #expect(scrub.held == pose)
        #expect(scrub.lift(names: names, at: lift) == "6")
        #expect(scrub.lane == nil)
        #expect(scrub.held == nil)
        #expect(!scrub.isRunning)
    }

    @Test func theChartStandsStillWhileTheFingerMoves() {
        var scrub = ChronologyScrub()
        scrub.begin(reach, names: names, at: pose, moving: false)
        for travel in stride(from: -60, through: 60, by: 5) as StrideThrough<CGFloat> {
            scrub.drag(by: travel)
            #expect(scrub.held == pose)
        }
    }

    /// A new number gives the picture a new identity, which drops the motion that still runs.
    @Test func onlyAFingerOnAMovingChartCatchesIt() {
        var scrub = ChronologyScrub()
        scrub.begin(reach, names: names, at: pose, moving: false)
        #expect(scrub.catches == 0)
        scrub.cancel()
        scrub.begin(reach, names: names, at: pose, moving: true)
        #expect(scrub.catches == 1)
        _ = scrub.lift(names: names, at: lift)
        #expect(scrub.catches == 1)
    }

    @Test func aLibraryUpdateCancelsThePickWhenLaneIdentitiesChange() {
        var scrub = ChronologyScrub()
        scrub.begin(reach, names: names, at: pose, moving: false)
        scrub.drag(by: 13)
        #expect(scrub.lane == 6)
        var updated = names
        updated.insert("New composer", at: 0)
        #expect(scrub.lift(names: updated, at: lift) == nil)
        #expect(!scrub.isRunning)
        #expect(scrub.held == nil)
    }

    @Test func aTapRightAfterALiftDoesNothing() {
        var scrub = ChronologyScrub()
        scrub.begin(reach, names: names, at: pose, moving: false)
        #expect(!scrub.tapIsLive(at: lift))
        _ = scrub.lift(names: names, at: lift)
        #expect(!scrub.tapIsLive(at: lift.addingTimeInterval(Chronology.Chart.tapAfterScrub / 2)))
        #expect(scrub.tapIsLive(at: lift.addingTimeInterval(Chronology.Chart.tapAfterScrub * 2)))
    }

    /// Notification Center cancels the touch, and a cancelled touch never lifts.
    @Test func aCancelledScrubLeavesNoPickAndTapsWork() {
        var scrub = ChronologyScrub()
        scrub.begin(reach, names: names, at: pose, moving: false)
        scrub.drag(by: 13)
        scrub.cancel()
        #expect(scrub.lane == nil)
        #expect(scrub.held == nil)
        #expect(scrub.tapIsLive(at: lift))
        #expect(scrub.lift(names: names, at: lift) == nil)
    }
}
