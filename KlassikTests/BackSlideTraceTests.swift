import CoreGraphics
import Testing

@testable import Klassik

struct BackSlideTraceTests {
    @Test func aTabChangeWithNoPageOnTopIsAReplace() {
        #expect(BackSlideTrace.replaced.summary == "replace drag=0 settle=0")
    }

    @Test func aPageSeenBetweenItsEndsIsASlide() {
        var trace = BackSlideTrace(width: 300)
        for offset: CGFloat in [0, 90, 210, 300] { trace.settled(at: offset) }
        trace.ended(completes: true)
        #expect(trace.outcome == .slide)
        #expect(trace.summary == "slide drag=0 settle=2")
    }

    /// A page that jumps from one end to the other is never seen moving.
    @Test func aPageOnlyAtItsEndsIsAReplace() {
        var trace = BackSlideTrace(width: 300)
        for offset: CGFloat in [0, 300, 300] { trace.settled(at: offset) }
        trace.ended(completes: true)
        #expect(trace.outcome == .replace)
    }

    @Test func aDragCountsEachPlaceTheFingerMovesThePageTo() {
        var trace = BackSlideTrace(width: 300)
        for offset: CGFloat in [20, 60, 60, 120] { trace.dragged(to: offset) }
        trace.settled(at: 200)
        trace.ended(completes: true)
        #expect(trace.summary == "slide drag=3 settle=1")
    }

    @Test func aShortDragThatReturnsIsACancel() {
        var trace = BackSlideTrace(width: 300)
        trace.dragged(to: 40)
        trace.settled(at: 20)
        trace.ended(completes: false)
        #expect(trace.outcome == .cancel)
    }

    @Test func aBackThatHasNotEndedIsRunning() {
        var trace = BackSlideTrace(width: 300)
        trace.dragged(to: 40)
        #expect(trace.summary == "running drag=1 settle=0")
    }
}
