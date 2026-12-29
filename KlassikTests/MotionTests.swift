import Foundation
import SwiftUI
import Testing

@testable import Klassik

/// The hand-over of the speed of a finger to the standard spring.
struct MotionTests {
    /// Where the spring stands after some time, with the speed that the motion types give it.
    private func place(from: CGFloat, to: CGFloat, speed: CGFloat, after time: TimeInterval) -> Double {
        let way = Double(to - from)
        let start = Motion.startSpeed(speed, from: from, to: to)
        return Double(from) + Motion.spring.value(target: way, initialVelocity: start * way, time: time)
    }

    /// The token file names the length of Apple's spring for the specimen. The app must show the same one.
    @Test @MainActor func theSpringHasTheLengthOfTheTokenFile() throws {
        let tokens = try TokensTests.load("klassik.tokens.json")
        let token = try TokensTests.token("motion.duration.spring", in: tokens)
        let value = try #require(token["$value"] as? [String: Any])
        #expect(value["value"] as? Double == Motion.spring.duration * 1000)
        #expect(Motion.spring.bounce == 0)
    }

    /// Down to the bottom edge, up to its place, and sideways off the screen.
    @Test(arguments: [(200, 850, 1500), (100, 0, -400), (240, 400, 900)] as [(CGFloat, CGFloat, CGFloat)])
    func aViewGoesOnAtTheSpeedOfTheFinger(from: CGFloat, to: CGFloat, speed: CGFloat) {
        let moment = 0.001
        let moved = place(from: from, to: to, speed: speed, after: moment) - Double(from)
        #expect(abs(moved / moment - Double(speed)) < abs(Double(speed)) * 0.1, "\(moved / moment)")
    }

    /// A gap would show at the edge of the screen.
    @Test(arguments: [-300, -2000, -20000] as [CGFloat])
    func aThrowBackNeverPassesItsPlace(speed: CGFloat) {
        for step in 0...200 {
            let reached = place(from: 150, to: 0, speed: speed, after: Double(step) / 100)
            #expect(reached >= -0.001, "\(reached) after \(step) steps")
        }
    }

    @Test func aTapStartsAtRest() {
        #expect(Motion.startSpeed(0, from: 0, to: 850) == 0)
    }

    /// A finger that still moves away gives a speed against the way.
    @Test func aFingerThatMovesAwayStartsAgainstTheWay() {
        #expect(Motion.startSpeed(200, from: 100, to: 0) == -2)
    }

    @Test func aViewInItsPlaceTakesNoSpeed() {
        #expect(Motion.startSpeed(3000, from: 0, to: 0) == 0)
        #expect(Motion.startSpeed(3000, from: 0.2, to: 0) == 0)
    }

    @Test func aScrollGlidesOnlyToANearPlace() {
        #expect(Motion.glides(passing: 0))
        #expect(Motion.glides(passing: Motion.glideRows))
        #expect(!Motion.glides(passing: Motion.glideRows + 1))
        #expect(!Motion.glides(passing: 3000))
    }

    /// The limit is the highest speed that the spring itself has on this way.
    @Test func theTopSpeedIsThatOfTheSpring() {
        let speeds = (0...500).map { step in
            Double(Motion.spring.velocity(target: 128.0, initialVelocity: 0, time: Double(step) / 1000))
        }
        #expect(abs((speeds.max() ?? 0) - Double(Motion.topSpeed(over: 128))) < 1)
    }

    @Test func aLongPullOrAFlingClosesAView() {
        #expect(PullLift(pull: 121).leaves(fling: 240))
        #expect(!PullLift(pull: 119).leaves(fling: 240))
        #expect(PullLift(pull: 60, speed: 800).leaves(fling: 240))
        #expect(!PullLift(pull: 60, speed: 600).leaves(fling: 240))
        #expect(PullLift(pull: 60, speed: 600).leaves(fling: 120))
    }

    /// The view would go up with the finger and then turn round.
    @Test func aFingerThatMovesUpAgainKeepsTheView() {
        #expect(!PullLift(pull: 300, speed: -500).leaves(fling: 240))
    }

    @Test func aLiftSendsASheetToOneOfItsEnds() {
        #expect(PullLift(pull: 60).end(travel: 60, heading: .up, fling: 240) == .up)
        #expect(PullLift(pull: 200).end(travel: 200, heading: .up, fling: 240) == .down)
        #expect(PullLift(pull: 20, speed: 1500).end(travel: 6, heading: .up, fling: 240) == .down)
        #expect(PullLift(pull: 500, speed: -800).end(travel: -90, heading: .down, fling: 240) == .up)
    }

    /// A touch can catch a sheet far from both ends and lift at once.
    @Test(arguments: [SheetEnd.up, .down]) func aFingerThatStoodStillLetsTheSheetGoOn(heading: SheetEnd) {
        #expect(PullLift(pull: 500).end(travel: 2, heading: heading, fling: 240) == heading)
        #expect(PullLift(pull: 30).end(travel: 0, heading: heading, fling: 240) == heading)
    }

    @Test func aFingerAboveItsStartPullsNothing() {
        #expect(PullLift(pull: -40, speed: 2000) == PullLift(pull: 0, speed: 2000))
        #expect(!PullLift(pull: -40, speed: 2000).leaves(fling: 240))
    }
}
