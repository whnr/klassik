import Testing
import UIKit

@testable import Klassik

/// The player rests only at its two ends, whatever interrupts its motion.
@MainActor
struct PlayerSheetTests {
    /// A sheet in a window of its own, as large as the display.
    @MainActor
    private final class Stage {
        let window: UIWindow
        let sheet: PlayerSheet
        let content = UIView()
        var turns: [SheetEnd] = []
        var height: CGFloat { window.bounds.height }

        init(reducesMotion: Bool = false) throws {
            let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
            window = UIWindow(windowScene: scene)
            sheet = PlayerSheet(content: content, layout: PlayerOverlayLayout(), reducesMotion: { reducesMotion })
            sheet.corner = 55
            let controller = UIViewController()
            window.rootViewController = controller
            window.isHidden = false
            sheet.frame = controller.view.bounds
            controller.view.addSubview(sheet)
            sheet.turned = { [weak self] in self?.turns.append($0) }
            window.layoutIfNeeded()
        }

        func close() { window.isHidden = true }

        func wait(for place: PlayerPlace) async throws {
            for _ in 0..<100 where sheet.place != place { try await Task.sleep(for: .milliseconds(50)) }
            try #require(sheet.place == place)
        }

        /// Waits until the screen shows the player between its ends.
        func waitBetweenEnds() async throws {
            for _ in 0..<200 where !isBetweenEnds { try await Task.sleep(for: .milliseconds(10)) }
            try #require(isBetweenEnds, "The player never showed on its way")
        }

        private var isBetweenEnds: Bool { sheet.offset > height * 0.1 && sheet.offset < height * 0.9 }
    }

    @Test func thePlayerRestsAtTheTopAndBelowTheScreen() async throws {
        let stage = try Stage()
        defer { stage.close() }
        #expect(stage.sheet.offset == stage.height)
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        #expect(stage.sheet.offset == 0)
        stage.sheet.show(.down)
        try await stage.wait(for: .down)
        #expect(stage.sheet.offset == stage.height)
        #expect(stage.turns.isEmpty, "Only a finger reports an end")
    }

    /// The place where the finger let go must not stay in the player that opens again.
    @Test func aPlayerThatOpensAgainOnItsWayDownStandsAtTheTop() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        stage.sheet.grab()
        stage.sheet.pull(by: stage.height * 0.4)
        #expect(stage.sheet.offset == stage.height * 0.4)
        // Slowly, so that the player is still on its way when it opens again.
        stage.window.layer.speed = 0.2
        stage.sheet.letGo(speed: 300, travel: stage.height * 0.4)
        #expect(stage.turns == [.down])
        try await stage.waitBetweenEnds()
        #expect(stage.sheet.place == .moving)
        stage.sheet.show(.up)
        stage.window.layer.speed = 1
        try await stage.wait(for: .up)
        #expect(stage.sheet.offset == 0)
        // The end of the replaced motion changes nothing later.
        try await Task.sleep(for: .seconds(1))
        #expect(stage.sheet.place == .up)
        #expect(stage.sheet.offset == 0)
    }

    @Test func aFingerCatchesAMovingPlayerWithoutAJump() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.window.layer.speed = 0.1
        stage.sheet.show(.up)
        try await stage.waitBetweenEnds()
        let point = CGPoint(x: 100, y: stage.height - 1)
        #expect(stage.sheet.hitTest(point, with: nil) === stage.sheet, "The finger misses the moving player")
        let shown = stage.sheet.offset
        stage.sheet.grab()
        #expect(abs(stage.sheet.offset - shown) < 2)
        stage.sheet.pull(by: -20)
        #expect(abs(stage.sheet.offset - (shown - 20)) < 2)
        stage.sheet.pull(by: 0)
        // A finger that only touched it lets the player go on.
        stage.window.layer.speed = 1
        stage.sheet.letGo(speed: 0, travel: 0)
        try await stage.wait(for: .up)
        #expect(stage.turns.isEmpty)
    }

    @Test func aFingerBringsAPlayerBackUp() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        stage.window.layer.speed = 0.1
        stage.sheet.show(.down)
        try await stage.waitBetweenEnds()
        stage.sheet.grab()
        stage.sheet.pull(by: -60)
        stage.window.layer.speed = 1
        stage.sheet.letGo(speed: -900, travel: -60)
        #expect(stage.turns == [.up])
        try await stage.wait(for: .up)
        #expect(stage.sheet.offset == 0)
    }

    /// The queue can end while a finger holds the player.
    @Test func aPlayerThatClosesUnderTheFingerLeaves() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        stage.sheet.grab()
        stage.sheet.pull(by: 90)
        stage.sheet.show(.down)
        stage.sheet.pull(by: 40)
        stage.sheet.letGo(speed: -500, travel: 40)
        try await stage.wait(for: .down)
        #expect(stage.sheet.offset == stage.height)
        #expect(stage.turns.isEmpty)
    }

    @Test func aLayoutPassInAMotionKeepsTheEnd() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.sheet.show(.up)
        stage.sheet.frame.size.height -= 100
        stage.sheet.layoutIfNeeded()
        try await stage.wait(for: .up)
        #expect(stage.sheet.offset == 0)
        stage.sheet.show(.down)
        try await stage.wait(for: .down)
        #expect(stage.sheet.offset == stage.sheet.bounds.height)
    }

    @Test func theCornersAreRoundOnlyWhileThePlayerMoves() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let layer = stage.sheet.panel.layer
        #expect(layer.cornerRadius == 0)
        stage.sheet.show(.up)
        #expect(layer.cornerRadius == 55)
        #expect(layer.masksToBounds)
        try await stage.wait(for: .up)
        #expect(layer.cornerRadius == 0)
        stage.sheet.grab()
        #expect(layer.cornerRadius == 55)
        stage.sheet.letGo(speed: 0, travel: 0)
        try await stage.wait(for: .up)
        #expect(layer.cornerRadius == 0)
    }

    @Test func reduceMotionFadesThePlayerInItsPlace() async throws {
        let stage = try Stage(reducesMotion: true)
        defer { stage.close() }
        stage.sheet.show(.up)
        #expect(stage.sheet.panel.transform.ty == 0, "The player moves")
        try await stage.wait(for: .up)
        #expect(stage.sheet.panel.alpha == 1)
        stage.sheet.grab()
        stage.sheet.pull(by: 200)
        #expect(stage.sheet.offset == 200, "The player does not follow the finger")
        stage.sheet.letGo(speed: 0, travel: 200)
        #expect(stage.sheet.panel.transform.ty == 200, "The player moves on without the finger")
        try await stage.wait(for: .down)
        #expect(stage.sheet.offset == stage.height)
        #expect(stage.sheet.panel.alpha == 1)
    }

    @Test func theClosedPlayerTakesNoTouch() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let point = CGPoint(x: 100, y: 300)
        #expect(stage.sheet.hitTest(point, with: nil) == nil)
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        #expect(stage.sheet.hitTest(point, with: nil) === stage.content)
    }

    /// Only a page at its top gives the pull to the player. Everywhere else the drag scrolls.
    @Test func aScrolledPageKeepsTheDrag() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 100, width: 300, height: 400))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentInset.top = 20
        scroll.contentSize = CGSize(width: 300, height: 2000)
        stage.content.addSubview(scroll)
        let row = CGPoint(x: 100, y: 300)
        scroll.contentOffset.y = -20
        #expect(stage.sheet.isAtTop(row))
        scroll.contentOffset.y = 60
        #expect(!stage.sheet.isAtTop(row))
        #expect(stage.sheet.isAtTop(CGPoint(x: 100, y: 40)), "The handle always moves the player")
        #expect(stage.sheet.gestureRecognizer(stage.sheet.pan, shouldBeRequiredToFailBy: scroll.panGestureRecognizer))
    }
}
