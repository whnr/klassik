import Testing
import UIKit

@testable import Klassik

@MainActor
struct PlaceBackTransitionTests {
    private let width: CGFloat = 400

    /// A tab change blocks the main thread, so the page follows the finger only when the tab waits for the lift.
    /// A stalled main thread can also merge the moves of a full swipe, so the end is the first to report them here.
    @Test func aFullSwipeShowsThePictureAndGoesBackOnLift() async throws {
        let swipe = try await slide(distance: 0.7, cancelled: false)
        #expect(swipe.backsWhileDown == 0, "The tab changed under the finger")
        #expect(swipe.showedPicture, "No picture under the page")
        #expect(swipe.backs == 1)
        #expect(!swipe.keepsPicture, "The picture covers the place")
    }

    /// The tab holds the focus and the keyboard, so a swipe that never changes it leaves both as they were.
    @Test func aShortSwipeNeverChangesTheTab() async throws {
        let swipe = try await slide(distance: 0.1, cancelled: false)
        #expect(swipe.showedPicture, "No picture under the page")
        #expect(swipe.backs == 0)
        #expect(!swipe.keepsPicture, "The picture covers the place")
    }

    @Test func aCancelledSwipeNeverChangesTheTab() async throws {
        let swipe = try await slide(distance: 0.7, cancelled: true)
        #expect(swipe.backs == 0)
        #expect(!swipe.keepsPicture, "The picture covers the place")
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

    private struct Swipe {
        var backsWhileDown = 0
        var backs = 0
        var showedPicture = false
        var keepsPicture = false
    }

    /// Swipes over a real window. `distance` is a part of its width.
    private func slide(distance: CGFloat, cancelled: Bool) async throws -> Swipe {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = try #require(scene.windows.first)
        let surface = UIView()
        window.addSubview(surface)
        defer { surface.removeFromSuperview() }
        let transition = PlaceBackTransition()
        transition.surface = surface
        let picture = UIView()
        var swipe = Swipe()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            transition.onCompletion = { done.resume() }
            transition.beginDrag(
                pageWidth: window.bounds.width, bottom: 0,
                showPrevious: {
                    surface.addSubview(picture)
                    return picture
                },
                goBack: { swipe.backs += 1 })
            swipe.showedPicture = picture.superview === surface
            swipe.backsWhileDown = swipe.backs
            transition.endDrag(
                distance: window.bounds.width * distance, velocity: 0, cancelled: cancelled, reduceMotion: false)
        }
        swipe.keepsPicture = picture.superview != nil
        #expect(!transition.isRunning)
        return swipe
    }

    private func goesBackWithoutASlide(distance: CGFloat, cancelled: Bool = false) -> Bool {
        let transition = PlaceBackTransition()
        var isBack = false
        transition.beginDrag(pageWidth: width, bottom: 0, showPrevious: { UIView() }, goBack: { isBack = true })
        #expect(!isBack, "The tab changed under the finger")
        transition.endDrag(distance: distance, velocity: 0, cancelled: cancelled, reduceMotion: false)
        #expect(!transition.isRunning)
        return isBack
    }
}
