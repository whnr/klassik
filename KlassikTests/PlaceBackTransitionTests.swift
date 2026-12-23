import Testing
import UIKit

@testable import Klassik

@MainActor
struct PlaceBackTransitionTests {
    private let width: CGFloat = 400

    /// A stalled main thread merges the moves of a full swipe, so the end of the drag is the first to report them.
    @Test func aFullSwipeSeenOnlyAtItsEndGoesBack() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = try #require(scene.windows.first)
        let surface = UIView()
        window.addSubview(surface)
        defer { surface.removeFromSuperview() }
        let transition = PlaceBackTransition()
        transition.surface = surface
        var isBack = false
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            transition.onCompletion = { done.resume() }
            transition.beginDrag(pageWidth: window.bounds.width, bottom: 0) {
                isBack = true
                return { isBack = false }
            }
            #expect(isBack, "The page did not start to slide")
            transition.endDrag(distance: window.bounds.width * 0.7, velocity: 0, cancelled: false, reduceMotion: false)
        }
        #expect(isBack)
        #expect(!transition.isRunning)
    }

    /// Without a window the page cannot slide. The swipe still goes back, as the arrow does.
    @Test func aFullSwipeGoesBackWithoutASlide() {
        #expect(goesBackWithoutASlide(distance: 280))
    }

    @Test func aShortSwipeStaysWithoutASlide() {
        #expect(!goesBackWithoutASlide(distance: 60))
    }

    @Test func aCancelledSwipeStaysWithoutASlide() {
        #expect(!goesBackWithoutASlide(distance: 280, cancelled: true))
    }

    private func goesBackWithoutASlide(distance: CGFloat, cancelled: Bool = false) -> Bool {
        let transition = PlaceBackTransition()
        var isBack = false
        transition.beginDrag(pageWidth: width, bottom: 0) {
            isBack = true
            return { isBack = false }
        }
        transition.endDrag(distance: distance, velocity: 0, cancelled: cancelled, reduceMotion: false)
        #expect(!transition.isRunning)
        return isBack
    }
}
