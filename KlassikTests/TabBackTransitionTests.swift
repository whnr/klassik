import Testing
import UIKit

@testable import Klassik

@MainActor
struct TabBackTransitionTests {
    private let width: CGFloat = 400

    /// A tab change blocks the main thread, so the page follows the finger only when the tab waits for the lift.
    /// A stalled main thread can also merge the moves of a full swipe, so the end is the first to report them here.
    @Test func aFullSwipeShowsThePictureAndGoesBackOnLift() async throws {
        let swipe = try await slide(distance: 0.7, cancelled: false)
        #expect(swipe.backsWhileDown == 0, "The tab changed under the finger")
        #expect(swipe.showedPicture, "No picture under the page")
        #expect(swipe.backs == 1)
        #expect(!swipe.keepsPicture, "The picture covers the tab")
    }

    /// The tab holds the focus and the keyboard, so a swipe that never changes it leaves both as they were.
    @Test func aShortSwipeNeverChangesTheTab() async throws {
        let swipe = try await slide(distance: 0.1, cancelled: false)
        #expect(swipe.showedPicture, "No picture under the page")
        #expect(swipe.backs == 0)
        #expect(!swipe.keepsPicture, "The picture covers the tab")
    }

    @Test func aCancelledSwipeNeverChangesTheTab() async throws {
        let swipe = try await slide(distance: 0.7, cancelled: true)
        #expect(swipe.backs == 0)
        #expect(!swipe.keepsPicture, "The picture covers the tab")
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

    /// The spring rests slowly. A second swipe must not wait for it, and its page must outlive the end of the first.
    @Test func aSecondSwipeStartsWhileTheFirstSettles() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = try #require(scene.windows.first)
        let surface = UIView()
        window.addSubview(surface)
        defer { surface.removeFromSuperview() }
        let transition = TabBackTransition()
        transition.surface = surface
        let pictures = [UIView(), UIView()]
        var backs = 0
        func begin(_ picture: UIView) {
            transition.beginDrag(
                pageWidth: window.bounds.width, bottom: 0,
                showPrevious: {
                    surface.addSubview(picture)
                    return picture
                }, goBack: { backs += 1 })
        }
        begin(pictures[0])
        transition.endDrag(distance: window.bounds.width * 0.7, velocity: 500, cancelled: false, reduceMotion: false)
        begin(pictures[1])
        #expect(pictures[0].superview == nil, "The first picture stays")
        #expect(transition.isTracking, "The second swipe did not start")
        // Longer than the first slide needs to end.
        try await Task.sleep(for: .seconds(2))
        #expect(transition.isTracking)
        #expect(pictures[1].superview === surface, "The end of the first slide removed the second picture")
        transition.endDrag(distance: 0, velocity: 0, cancelled: true, reduceMotion: false)
        #expect(backs == 1)
    }

    /// The last frame still shows the page of the first Back. The picture of the second must hold only the new tab.
    @Test func theSecondPageHoldsNoStripOfTheFirst() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        let tab: UIView = controller.view
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        // The first page must still slide when the second Back starts, also on a slow runner.
        window.layer.speed = 0.1
        // The right edge of the page: the last part that a page on its way out leaves.
        let edge = CGPoint(x: window.bounds.maxX - Measure.timeline - 4, y: window.bounds.midY)
        let transition = TabBackTransition()
        transition.surface = tab
        tab.backgroundColor = .red
        try await wait(for: .red, at: edge, in: window)
        transition.perform(reduceMotion: false, bottom: 0) { tab.backgroundColor = .green }
        // The strip that the page has left shows the new tab, and the edge still shows the page.
        let left = CGPoint(x: Measure.timeline + 1, y: edge.y)
        try await wait(for: .green, at: left, in: window)
        #expect(colour(at: edge, in: window) == .red, "The first page is gone, so the test proves nothing")
        transition.beginDrag(
            pageWidth: window.bounds.width, bottom: 0,
            showPrevious: {
                let picture = UIView(frame: tab.bounds)
                picture.backgroundColor = .blue
                tab.addSubview(picture)
                return picture
            }, goBack: {})
        // Blue at the margin proves that this frame has the second Back.
        try await wait(for: .blue, at: CGPoint(x: Measure.timeline / 2, y: edge.y), in: window)
        #expect(colour(at: edge, in: window) == .green)
        transition.endDrag(distance: 0, velocity: 0, cancelled: true, reduceMotion: false)
    }

    private enum Colour { case red, green, blue, other }

    private func wait(for wanted: Colour, at point: CGPoint, in window: UIWindow) async throws {
        var shown = colour(at: point, in: window)
        for _ in 0..<100 {
            if shown == wanted { break }
            try await Task.sleep(for: .milliseconds(50))
            shown = colour(at: point, in: window)
        }
        try #require(shown == wanted)
    }

    /// The colour of a point in the last frame of a window.
    private func colour(at point: CGPoint, in window: UIWindow) -> Colour {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        let spot = CGRect(x: point.x.rounded(.down), y: point.y.rounded(.down), width: 1, height: 1)
        guard let part = image.cgImage?.cropping(to: spot),
            let context = CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let pixel = context.data?.assumingMemoryBound(to: UInt8.self)
        else { return .other }
        context.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        switch [pixel[0] > 128, pixel[1] > 128, pixel[2] > 128] {
        case [true, false, false]: return .red
        case [false, true, false]: return .green
        case [false, false, true]: return .blue
        default: return .other
        }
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
        let transition = TabBackTransition()
        transition.surface = surface
        let picture = UIView()
        var swipe = Swipe()
        var isDone = false
        transition.onCompletion = { isDone = true }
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
        // An end that never comes fails the test and does not hold the run.
        for _ in 0..<1000 where !isDone { try await Task.sleep(for: .milliseconds(10)) }
        try #require(isDone, "The slide did not end")
        swipe.keepsPicture = picture.superview != nil
        #expect(!transition.isRunning)
        return swipe
    }

    private func goesBackWithoutASlide(distance: CGFloat, cancelled: Bool = false) -> Bool {
        let transition = TabBackTransition()
        var isBack = false
        transition.beginDrag(pageWidth: width, bottom: 0, showPrevious: { UIView() }, goBack: { isBack = true })
        #expect(!isBack, "The tab changed under the finger")
        transition.endDrag(distance: distance, velocity: 0, cancelled: cancelled, reduceMotion: false)
        #expect(!transition.isRunning)
        return isBack
    }
}
