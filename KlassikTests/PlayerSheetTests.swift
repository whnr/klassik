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
        let layout = PlayerOverlayLayout()
        var turns: [SheetEnd] = []
        var height: CGFloat { window.bounds.height }
        /// A place near the bottom of the screen, where the player shows early.
        var finger: CGPoint { CGPoint(x: 100, y: height - 1) }

        init(reducesMotion: Bool = false) throws {
            let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
            window = UIWindow(windowScene: scene)
            sheet = PlayerSheet(content: content, layout: layout, reducesMotion: { reducesMotion })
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

        /// Adds a page that scrolls, at its top. It stands 100 points below the top of the player.
        func addPage() -> UIScrollView {
            let scroll = UIScrollView(frame: CGRect(x: 0, y: 100, width: 300, height: 400))
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.contentInset.top = 20
            scroll.contentSize = CGSize(width: 300, height: 2000)
            scroll.contentOffset.y = -20
            content.addSubview(scroll)
            return scroll
        }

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
        stage.sheet.touch(at: stage.finger)
        stage.sheet.pull(by: stage.height * 0.4)
        #expect(stage.sheet.offset == stage.height * 0.4)
        // Slowly, so that the player is still on its way when it opens again.
        stage.window.layer.speed = 0.2
        stage.sheet.letGo(speed: 300)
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
        #expect(stage.sheet.hitTest(stage.finger, with: nil) === stage.sheet, "The finger misses the moving player")
        let shown = stage.sheet.offset
        stage.sheet.touch(at: stage.finger)
        #expect(abs(stage.sheet.offset - shown) < 2)
        stage.sheet.pull(by: -20)
        #expect(abs(stage.sheet.offset - (shown - 20)) < 2)
        stage.sheet.pull(by: 20)
        // A finger that only touched it lets the player go on.
        stage.window.layer.speed = 1
        stage.sheet.letGo(speed: 0)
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
        stage.sheet.touch(at: stage.finger)
        stage.sheet.pull(by: -60)
        stage.window.layer.speed = 1
        stage.sheet.letGo(speed: -900)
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
        stage.sheet.touch(at: stage.finger)
        stage.sheet.pull(by: 90)
        stage.sheet.show(.down)
        stage.sheet.pull(by: 40)
        stage.sheet.letGo(speed: -500)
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
        stage.sheet.touch(at: stage.finger)
        stage.sheet.pull(by: 5)
        #expect(layer.cornerRadius == 55)
        stage.sheet.letGo(speed: 0)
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
        stage.sheet.touch(at: stage.finger)
        stage.sheet.pull(by: 200)
        #expect(stage.sheet.offset == 200, "The player does not follow the finger")
        stage.sheet.letGo(speed: 0)
        #expect(stage.sheet.panel.transform.ty == 200, "The player moves on without the finger")
        try await stage.wait(for: .down)
        #expect(stage.sheet.offset == stage.height)
        #expect(stage.sheet.panel.alpha == 1)
    }

    @Test func reduceMotionFadesAPlayerThatReturns() async throws {
        let stage = try Stage(reducesMotion: true)
        defer { stage.close() }
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        stage.sheet.touch(at: stage.finger)
        stage.sheet.pull(by: 60)
        stage.sheet.letGo(speed: 0)
        #expect(stage.sheet.panel.transform.ty == 0, "The player moves back without the finger")
        #expect(stage.sheet.panel.layer.animation(forKey: "opacity") != nil, "The player does not fade")
        #expect(stage.sheet.panel.layer.animation(forKey: "transform") == nil)
        try await stage.wait(for: .up)
        #expect(stage.sheet.panel.alpha == 1)
        #expect(stage.turns.isEmpty)
    }

    @Test func reduceMotionTurnsAFadeRound() async throws {
        let stage = try Stage(reducesMotion: true)
        defer { stage.close() }
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        stage.sheet.touch(at: stage.finger)
        stage.sheet.pull(by: 200)
        stage.sheet.letGo(speed: 0)
        #expect(stage.turns == [.down])
        stage.sheet.show(.up)
        #expect(stage.sheet.panel.transform.ty == 0, "The player moves back")
        #expect(stage.sheet.panel.layer.animation(forKey: "transform") == nil)
        try await stage.wait(for: .up)
        #expect(stage.sheet.panel.alpha == 1)
        #expect(stage.sheet.offset == 0)
    }

    /// A tab that a second finger taps wins over the finger on a player that already went down.
    @Test func aCallForTheSameEndTakesThePlayerFromTheFinger() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        stage.window.layer.speed = 0.1
        stage.sheet.show(.down)
        try await stage.waitBetweenEnds()
        stage.sheet.touch(at: stage.finger)
        #expect(stage.sheet.place == .held)
        stage.sheet.pull(by: -20)
        stage.window.layer.speed = 1
        stage.sheet.show(.down)
        stage.sheet.pull(by: -40)
        stage.sheet.letGo(speed: -900)
        try await stage.wait(for: .down)
        #expect(stage.turns.isEmpty)
    }

    /// VoiceOver reads the player, and not the page, until the player is down.
    @Test func thePlayerCoversThePageUntilItIsDown() async throws {
        let stage = try Stage()
        defer { stage.close() }
        var departures = 0
        stage.sheet.left = { departures += 1 }
        #expect(!stage.layout.coversPage(isOpen: false))
        #expect(stage.layout.coversPage(isOpen: true))
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        stage.window.layer.speed = 0.1
        stage.sheet.show(.down)
        try await stage.waitBetweenEnds()
        #expect(stage.layout.coversPage(isOpen: false))
        #expect(departures == 0)
        stage.window.layer.speed = 1
        try await stage.wait(for: .down)
        for _ in 0..<100 where stage.layout.place != .down { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!stage.layout.coversPage(isOpen: false))
        #expect(departures == 1)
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

    /// One touch scrolls the page to its top, pulls the player, brings it back and scrolls the page again.
    @Test func oneTouchGoesFromThePageToThePlayerAndBack() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        let scroll = stage.addPage()
        scroll.contentOffset.y = 60
        stage.sheet.touch(at: CGPoint(x: 100, y: 300))
        stage.sheet.pull(by: 30)
        #expect(stage.sheet.place == .up, "The player takes a drag that the page can scroll")
        scroll.contentOffset.y = -20
        stage.sheet.pull(by: 40)
        #expect(stage.sheet.place == .held)
        #expect(stage.sheet.offset == 40)
        scroll.contentOffset.y = -70
        #expect(scroll.contentOffset.y == -20, "The page bounces under a finger that moves the player")
        scroll.contentOffset.y = 15
        #expect(scroll.contentOffset.y == -20, "The page scrolls while the player is on its way up")
        stage.sheet.pull(by: -60)
        #expect(stage.sheet.place == .up)
        #expect(stage.sheet.offset == 0)
        scroll.contentOffset.y = 30
        #expect(scroll.contentOffset.y == 30, "The page does not take the finger back")
        stage.sheet.pull(by: 10)
        #expect(stage.sheet.offset == 0)
        scroll.contentOffset.y = -20
        stage.sheet.pull(by: 10)
        #expect(stage.sheet.offset == 10)
        stage.sheet.letGo(speed: 0)
        try await stage.wait(for: .up)
        #expect(stage.turns.isEmpty)
        scroll.contentOffset.y = 80
        #expect(scroll.contentOffset.y == 80, "The page stays fixed after the touch")
    }

    @Test func aPullAboveTheRowsMovesThePlayerOfAScrolledPage() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        stage.addPage().contentOffset.y = 60
        stage.sheet.touch(at: CGPoint(x: 100, y: 40))
        stage.sheet.pull(by: 25)
        #expect(stage.sheet.offset == 25)
    }

    /// The touch that stops a moving player reaches the page, so that it can scroll when the player is up.
    @Test func aFingerThatCatchesThePlayerCanScrollThePage() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.sheet.show(.up)
        try await stage.wait(for: .up)
        let scroll = stage.addPage()
        stage.window.layer.speed = 0.1
        stage.sheet.show(.down)
        try await stage.waitBetweenEnds()
        let point = CGPoint(x: 100, y: stage.sheet.offset + 200)
        #expect(stage.sheet.hitTest(point, with: nil) === scroll)
        stage.sheet.touch(at: point)
        stage.sheet.pull(by: -stage.height)
        #expect(stage.sheet.place == .up)
        #expect(stage.turns == [.up])
        scroll.contentOffset.y = 30
        #expect(scroll.contentOffset.y == 30)
    }

    @Test func onlyTheScrollOfThePageRunsBesideThePull() throws {
        let stage = try Stage()
        defer { stage.close() }
        let scroll = stage.addPage()
        let pan = stage.sheet.pan
        #expect(stage.sheet.gestureRecognizer(pan, shouldRecognizeSimultaneouslyWith: scroll.panGestureRecognizer))
        let press = UILongPressGestureRecognizer()
        scroll.addGestureRecognizer(press)
        #expect(!stage.sheet.gestureRecognizer(pan, shouldRecognizeSimultaneouslyWith: press))
    }
}
