import Testing
import UIKit

@testable import Klassik

/// A stage with one page. The test changes the page as a tab change does.
@MainActor
private final class Stage: TabBackStage {
    let root: UIView
    var backPage: UIView?
    /// The page of the previous tab, which `showSelectedTab` puts on screen.
    var next: UIView?
    var bar: UIView?
    var screenCorner: CGFloat = 0

    init(in root: UIView, page: UIView) {
        self.root = root
        backPage = page
        root.addSubview(page)
    }

    func cover(with view: UIView) { root.addSubview(view) }

    func barPicture() -> UIView? { bar }

    func showSelectedTab() {
        guard let next else { return }
        backPage?.removeFromSuperview()
        root.insertSubview(next, at: 0)
        backPage = next
        self.next = nil
    }

    var slide: BackSlideView? { root.subviews.compactMap { $0 as? BackSlideView }.last }
}

@MainActor
struct TabBackTransitionTests {
    private let width: CGFloat = 400

    @Test func thePageBelowIsDarkAtTheStartAndClearAtTheEnd() {
        let start = BackSlideLook(distance: 0, width: width, reduceMotion: false)
        let half = BackSlideLook(distance: 200, width: width, reduceMotion: false)
        let end = BackSlideLook(distance: 400, width: width, reduceMotion: false)
        #expect([start.shade, half.shade, end.shade] == [1, 0.5, 0])
        #expect([start.page, half.page, end.page] == [0, 200, 400])
        #expect(start.below < half.below && half.below < 0)
        #expect(end.below == 0)
    }

    /// The page below moves less than the page on top, so no bare strip may open between them.
    @Test func thePagesLeaveNoGap() {
        for distance in stride(from: CGFloat(0), through: width, by: 20) {
            let look = BackSlideLook(distance: distance, width: width, reduceMotion: false)
            #expect(look.below + width >= look.page)
            #expect(look.below <= 0)
        }
    }

    @Test func thePageBelowStandsStillWithReduceMotion() {
        #expect(BackSlideLook(distance: 100, width: width, reduceMotion: true).below == 0)
    }

    @Test func aLookOutsideTheWayStaysAtItsEnds() {
        #expect(BackSlideLook(distance: -10, width: width, reduceMotion: false).shade == 1)
        #expect(BackSlideLook(distance: 500, width: width, reduceMotion: false).page == width)
        #expect(BackSlideLook(distance: 10, width: 0, reduceMotion: false).page == 0)
    }

    /// The first and the last line of the screen move with the page too, and the page below is darker beside it.
    @Test func thePageMovesWholeOverADimmedPage() async throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        let root = try #require(window.rootViewController?.view)
        let stage = try await drawnStage(in: window)
        let transition = TabBackTransition()
        transition.stage = stage
        transition.beginDrag(
            pageWidth: root.bounds.width, reduceMotion: false,
            previous: {
                let picture = UIView(frame: root.bounds.offsetBy(dx: 40, dy: 0))
                picture.backgroundColor = .blue
                return .picture(picture)
            }, goBack: {})
        transition.update(distance: root.bounds.width * 0.3)
        let (left, right) = (root.bounds.width * 0.2, root.bounds.width - 1)
        try await wait(for: .blue, at: CGPoint(x: left, y: root.bounds.midY), in: window)
        for y in [0, root.bounds.midY, root.bounds.maxY - 1] {
            let below = CGPoint(x: left, y: y)
            #expect(colour(at: CGPoint(x: 1, y: y), in: window) == .blue, "A third page shows at line \(y)")
            #expect(colour(at: below, in: window) == .blue, "The page below is not at line \(y)")
            let blue = try #require(rgb(at: below, in: window)?[2])
            #expect(blue < 245, "The page below is not dimmed at line \(y): \(blue)")
            #expect(colour(at: CGPoint(x: right, y: y), in: window) == .red, "The page is cut at line \(y)")
        }
        transition.endDrag(distance: 0, velocity: 0, cancelled: true)
    }

    @Test func theNavigationBarStaysAtItsPlace() async throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        let stage = try await drawnStage(in: window)
        let bar = UIView(frame: CGRect(x: 0, y: 60, width: window.bounds.width, height: 44))
        stage.bar = bar
        let frame = bar.frame
        let transition = TabBackTransition()
        transition.stage = stage
        transition.beginDrag(
            pageWidth: window.bounds.width, reduceMotion: false,
            previous: { .picture(UIView(frame: window.bounds)) }, goBack: {})
        transition.update(distance: 150)
        let slide = try #require(stage.slide)
        #expect(bar.superview === slide)
        #expect(bar.frame == frame)
        #expect(bar.transform == .identity)
        #expect(slide.page.transform.tx == 150)
        transition.endDrag(distance: 0, velocity: 0, cancelled: true)
    }

    /// A tab whose picture is old shows itself. The page below is then that page, never an empty view.
    @Test(arguments: [true, false], [true, false])
    func aDragWithoutAPictureShowsTheTabItself(completes: Bool, wasHidden: Bool) async throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        let root = try #require(window.rootViewController?.view)
        let stage = try await drawnStage(in: window)
        let leaving = try #require(stage.backPage)
        let below = UIView(frame: root.bounds)
        below.backgroundColor = .green
        below.accessibilityElementsHidden = wasHidden
        let liveBar = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 44))
        liveBar.alpha = 0.8
        let originalAlpha = liveBar.alpha
        let originalMask = CALayer()
        originalMask.frame = liveBar.bounds
        originalMask.backgroundColor = UIColor.white.cgColor
        liveBar.layer.mask = originalMask
        below.addSubview(liveBar)
        stage.bar = UIView()
        let transition = TabBackTransition()
        transition.stage = stage
        transition.beginDrag(
            pageWidth: root.bounds.width, reduceMotion: false,
            previous: {
                stage.next = below
                stage.showSelectedTab()
                return .liveHost(below, bar: liveBar)
            }, goBack: {})
        transition.update(distance: root.bounds.width * 0.3)
        #expect(below.window === window)
        #expect(below.transform == .identity, "A live host must keep its layout")
        #expect(below.accessibilityElementsHidden, "VoiceOver reads a page that can go")
        #expect(liveBar.alpha == originalAlpha, "The bar stays in layout")
        #expect(liveBar.layer.mask !== originalMask, "A second set of controls shows during the slide")
        #expect(liveBar.layer.mask?.bounds.isEmpty == true)
        // The navigator still selects the tab that leaves, so the end of a cancelled drag shows it again.
        if !completes { stage.next = leaving }
        transition.endDrag(distance: root.bounds.width * 0.7, velocity: 0, cancelled: !completes)
        try await waitForTheEnd(of: transition)
        let selected = completes ? below : leaving
        #expect(stage.backPage === selected)
        #expect(selected.window === window, "The selected page is missing")
        #expect(below.transform == .identity)
        #expect(below.accessibilityElementsHidden == wasHidden)
        #expect(liveBar.alpha == originalAlpha)
        #expect(liveBar.layer.mask === originalMask)
        #expect(stage.slide == nil)
    }

    /// With Reduce Motion the page follows the finger, but it moves no more when the finger lifts.
    @Test(arguments: [true, false]) func aSwipeFadesAtItsEndWithReduceMotion(completes: Bool) async throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        // The release must still run when the test reads it.
        window.layer.speed = 0.1
        let stage = try await drawnStage(in: window)
        let transition = TabBackTransition()
        transition.stage = stage
        transition.beginDrag(
            pageWidth: window.bounds.width, reduceMotion: true,
            previous: { .picture(UIView(frame: window.bounds)) }, goBack: {})
        let distance = window.bounds.width * 0.7
        transition.endDrag(distance: distance, velocity: 0, cancelled: !completes)
        let slide = try #require(stage.slide)
        let returning = try #require(slide.returning)
        #expect(abs(slide.page.transform.tx - distance) < 0.5, "The page moves after the finger lifts")
        #expect(slide.page.alpha == (completes ? 0 : 1))
        #expect(returning.alpha == (completes ? 0 : 1))
        #expect(returning.transform == .identity)
        #expect(returning.frame.size == window.bounds.size)
    }

    /// The page that moves has the corners of the display, so the page below shows beside them.
    @Test func thePageHasTheCornersOfTheDisplay() async throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        let root = try #require(window.rootViewController?.view)
        let stage = try await drawnStage(in: window)
        stage.screenCorner = 60
        let transition = TabBackTransition()
        transition.stage = stage
        transition.beginDrag(
            pageWidth: root.bounds.width, reduceMotion: false,
            previous: {
                let picture = UIView(frame: root.bounds)
                picture.backgroundColor = .blue
                return .picture(picture)
            }, goBack: {})
        let distance = root.bounds.width * 0.3
        transition.update(distance: distance)
        try await wait(for: .blue, at: CGPoint(x: distance - 20, y: root.bounds.midY), in: window)
        let edge: [(CGFloat, Colour)] = [(1, .blue), (root.bounds.midY, .red), (root.bounds.maxY - 2, .blue)]
        for (y, wanted) in edge {
            #expect(colour(at: CGPoint(x: distance + 4, y: y), in: window) == wanted, "The edge is wrong at line \(y)")
        }
        transition.endDrag(distance: 0, velocity: 0, cancelled: true)
    }

    /// The arrow shows the live page of the previous tab, which must stand in its place when the slide ends.
    @Test func theArrowSlidesOffTheLivePage() async throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        let stage = try await drawnStage(in: window)
        let next = UIView(frame: window.bounds)
        stage.next = next
        let transition = TabBackTransition()
        transition.stage = stage
        var backs = 0
        transition.perform(reduceMotion: false) { backs += 1 }
        #expect(stage.slide?.page.bounds.size == window.bounds.size, "The page is not whole")
        try await waitForTheEnd(of: transition)
        #expect(backs == 1)
        #expect(stage.backPage === next)
        #expect(next.transform == .identity)
        #expect(stage.slide == nil)
    }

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
        let window = try makeWindow()
        defer { window.isHidden = true }
        let stage = try await drawnStage(in: window)
        let transition = TabBackTransition()
        transition.stage = stage
        let pictures = [UIView(), UIView()]
        var backs = 0
        func begin(_ picture: UIView) {
            transition.beginDrag(
                pageWidth: window.bounds.width, reduceMotion: false, previous: { .picture(picture) },
                goBack: { backs += 1 })
        }
        begin(pictures[0])
        transition.endDrag(distance: window.bounds.width * 0.7, velocity: 500, cancelled: false)
        begin(pictures[1])
        #expect(pictures[0].superview == nil, "The first picture stays")
        #expect(transition.isTracking, "The second swipe did not start")
        // Longer than the first slide needs to end.
        try await Task.sleep(for: .seconds(2))
        #expect(transition.isTracking)
        #expect(pictures[1].window === window, "The end of the first slide removed the second picture")
        transition.endDrag(distance: 0, velocity: 0, cancelled: true)
        #expect(backs == 1)
    }

    /// The last frame still shows the page of the first Back. The picture of the second must hold only the new tab.
    @Test func theSecondPageHoldsNoStripOfTheFirst() async throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        let root = try #require(window.rootViewController?.view)
        // The first page must still slide when the second Back starts, also on a slow runner.
        window.layer.speed = 0.1
        // The right edge of the page: the last part that a page on its way out leaves.
        let edge = CGPoint(x: window.bounds.maxX - 4, y: window.bounds.midY)
        let first = UIView(frame: root.bounds)
        first.backgroundColor = .red
        let second = UIView(frame: root.bounds)
        second.backgroundColor = .green
        let stage = Stage(in: root, page: first)
        stage.next = second
        let transition = TabBackTransition()
        transition.stage = stage
        try await wait(for: .red, at: edge, in: window)
        transition.perform(reduceMotion: false) {}
        // The strip that the page has left shows the new tab, and the edge still shows the page.
        let left = CGPoint(x: 4, y: edge.y)
        try await wait(for: .green, at: left, in: window)
        #expect(colour(at: edge, in: window) == .red, "The first page is gone, so the test proves nothing")
        transition.beginDrag(
            pageWidth: window.bounds.width, reduceMotion: false,
            previous: {
                let picture = UIView(frame: root.bounds)
                picture.backgroundColor = .blue
                return .picture(picture)
            }, goBack: {})
        transition.update(distance: 100)
        // Blue beside the page proves that this frame has the second Back.
        try await wait(for: .blue, at: left, in: window)
        #expect(colour(at: edge, in: window) == .green)
        transition.endDrag(distance: 0, velocity: 0, cancelled: true)
    }

    /// A window of its own in the light look, so that the dimming has one known strength.
    private func makeWindow() throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIViewController()
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    /// A stage whose red page is on screen: a page without a drawn frame gives no picture.
    private func drawnStage(in window: UIWindow) async throws -> Stage {
        let root = try #require(window.rootViewController?.view)
        let page = UIView(frame: root.bounds)
        page.backgroundColor = .red
        let stage = Stage(in: root, page: page)
        try await wait(for: .red, at: CGPoint(x: root.bounds.midX, y: root.bounds.midY), in: window)
        return stage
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
        guard let pixel = rgb(at: point, in: window) else { return .other }
        switch pixel.map({ $0 > 128 }) {
        case [true, false, false]: return .red
        case [false, true, false]: return .green
        case [false, false, true]: return .blue
        default: return .other
        }
    }

    /// Red, green and blue of a point in the last frame of a window.
    private func rgb(at point: CGPoint, in window: UIWindow) -> [UInt8]? {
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
        else { return nil }
        context.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return [pixel[0], pixel[1], pixel[2]]
    }

    private struct Swipe {
        var backsWhileDown = 0
        var backs = 0
        var showedPicture = false
        var keepsPicture = false
    }

    /// An end that never comes fails the test and does not hold the run.
    private func waitForTheEnd(of transition: TabBackTransition) async throws {
        for _ in 0..<1000 where transition.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!transition.isRunning, "The slide did not end")
    }

    /// Swipes over a real window. `distance` is a part of its width.
    private func slide(distance: CGFloat, cancelled: Bool) async throws -> Swipe {
        let window = try makeWindow()
        defer { window.isHidden = true }
        let stage = try await drawnStage(in: window)
        let transition = TabBackTransition()
        transition.stage = stage
        let picture = UIView()
        var swipe = Swipe()
        transition.beginDrag(
            pageWidth: window.bounds.width, reduceMotion: false, previous: { .picture(picture) },
            goBack: { swipe.backs += 1 })
        swipe.showedPicture = picture.window === window
        swipe.backsWhileDown = swipe.backs
        transition.endDrag(distance: window.bounds.width * distance, velocity: 0, cancelled: cancelled)
        try await waitForTheEnd(of: transition)
        swipe.keepsPicture = picture.superview != nil
        #expect(picture.transform == .identity, "The next Back shows the picture out of place")
        #expect(!transition.isRunning)
        return swipe
    }

    private func goesBackWithoutASlide(distance: CGFloat, cancelled: Bool = false) -> Bool {
        let transition = TabBackTransition()
        var isBack = false
        transition.beginDrag(
            pageWidth: width, reduceMotion: false, previous: { .picture(UIView()) }, goBack: { isBack = true })
        #expect(!isBack, "The tab changed under the finger")
        transition.endDrag(distance: distance, velocity: 0, cancelled: cancelled)
        #expect(!transition.isRunning)
        return isBack
    }
}
