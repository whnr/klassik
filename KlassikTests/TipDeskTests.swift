import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Klassik

/// The rules of the tips: which one shows, when, and how often. The walk shows each tip at its control.
@MainActor
struct TipDeskTests {
    @MainActor private final class Gate {
        var isHeld = true
    }

    private static let early = tip("early", at: .timeline, order: 1)
    private static let page = tip("page", at: .libraryEdit, order: 2)
    private static let other = tip("other", at: .searchFilters, order: 3)
    private static let back = tip("back", at: .back, order: 8)
    private static let backFrame = CGRect(x: 16, y: 60, width: 44, height: 44)

    private static func tip(_ id: String, at control: TipControl, order: Int) -> ControlTip {
        ControlTip(id: id, control: control, order: order, symbol: "star", title: id, text: id)
    }

    private func defaults() throws -> UserDefaults { try #require(UserDefaults(suiteName: UUID().uuidString)) }

    /// A desk after Onboarding. Its timer never fires in a test, so `settle` stands for a page at rest.
    private func makeDesk(
        _ tips: [ControlTip] = [Self.early, Self.page, Self.other, Self.back], defaults: UserDefaults? = nil
    ) throws -> TipDesk {
        let desk = TipDesk(tips: tips, defaults: try defaults ?? self.defaults(), rest: .seconds(3600))
        desk.isOnboarding = false
        desk.stage = TipStage(area: CGRect(x: 0, y: 60, width: 400, height: 640), room: 140)
        return desk
    }

    // MARK: Shown once

    @Test func aTipShowsOnceOnADevice() throws {
        let device = try defaults()
        let anchor = UUID()
        let first = try makeDesk(defaults: device)
        first.offer(.libraryEdit, from: anchor, at: .bar(.bottom))
        #expect(first.open == nil, "The page must rest first")
        first.settle()
        #expect(first.open?.tip.id == "page")

        first.close(anchor)
        first.withdraw(anchor)
        first.offer(.libraryEdit, from: anchor, at: .bar(.bottom))
        first.settle()
        #expect(first.open == nil, "The closed tip came back")

        let second = try makeDesk(defaults: device)
        second.offer(.libraryEdit, from: anchor, at: .bar(.bottom))
        second.settle()
        #expect(second.open == nil, "The next launch showed the tip again")
    }

    @Test func aTipThatLeavesWithItsControlHasShown() throws {
        let desk = try makeDesk()
        let anchor = UUID()
        desk.offer(.libraryEdit, from: anchor, at: .bar(.bottom))
        desk.settle()
        desk.withdraw(anchor)
        #expect(desk.open == nil)
        #expect(desk.tip(at: .libraryEdit) == nil)
    }

    @Test func showTipsAgainStartsOver() throws {
        let device = try defaults()
        let desk = try makeDesk(defaults: device)
        let anchor = UUID()
        #expect(!desk.hasShown)
        desk.offer(.libraryEdit, from: anchor, at: .bar(.bottom))
        desk.settle()
        desk.close(anchor)
        #expect(desk.hasShown)

        desk.showAgain()
        #expect(!desk.hasShown)
        desk.settle()
        #expect(desk.open?.tip.id == "page")
    }

    // MARK: Order

    @Test func theTimelineGoesFirstAndThePageWaitsForItsNextOpening() throws {
        let desk = try makeDesk()
        let page = UUID()
        let timeline = UUID()
        desk.offer(.libraryEdit, from: page, at: .bar(.bottom))
        desk.offer(.timeline, from: timeline, at: .bar(.leading))
        desk.settle()
        #expect(desk.open?.tip.id == "early")

        desk.close(timeline)
        desk.settle()
        #expect(desk.open == nil, "The tip of the page did not wait for the next opening")

        desk.withdraw(page)
        desk.offer(.libraryEdit, from: page, at: .bar(.bottom))
        desk.settle()
        #expect(desk.open?.tip.id == "page")
    }

    @Test func neverTwoAtOnce() throws {
        let desk = try makeDesk()
        let page = UUID()
        desk.offer(.libraryEdit, from: page, at: .bar(.bottom))
        desk.settle()
        desk.offer(.timeline, from: UUID(), at: .bar(.leading))
        desk.settle()
        #expect(desk.open?.tip.id == "page", "The timeline replaced an open tip")

        desk.close(page)
        desk.settle()
        #expect(desk.open?.tip.id == "early", "The timeline tip did not follow the closed one")
    }

    // MARK: When none shows

    @Test func noTipDuringOnboarding() throws {
        let desk = try makeDesk()
        desk.isOnboarding = true
        desk.offer(.libraryEdit, from: UUID(), at: .bar(.bottom))
        desk.settle()
        #expect(desk.open == nil)

        desk.isOnboarding = false
        desk.settle()
        #expect(desk.open?.tip.id == "page")
    }

    @Test func aSheetOrAScrubHoldsTheTipBack() throws {
        let desk = try makeDesk()
        let gate = Gate()
        desk.isHeld = { gate.isHeld }
        desk.offer(.libraryEdit, from: UUID(), at: .bar(.bottom))
        #expect(desk.settle(), "The desk must look again while something holds the tip")
        #expect(desk.open == nil)

        gate.isHeld = false
        #expect(!desk.settle())
        #expect(desk.open?.tip.id == "page")
    }

    @Test func anotherPresentationClosesAnOpenTip() throws {
        let desk = try makeDesk()
        let gate = Gate()
        gate.isHeld = false
        desk.isOtherPresentationUp = { gate.isHeld }
        let anchor = UUID()
        desk.offer(.libraryEdit, from: anchor, at: .bar(.bottom))
        desk.settle()
        #expect(desk.open != nil)

        // The tip itself holds the page, but must survive a new layout.
        desk.isHeld = { true }
        desk.stage.room += 1
        #expect(desk.open != nil)

        gate.isHeld = true
        desk.stage.room += 1
        #expect(desk.open == nil)
        #expect(desk.tip(at: .libraryEdit) == nil)
    }

    @Test func aControlOutsideTheScreenWaits() throws {
        let desk = try makeDesk([Self.tip("row", at: .recording, order: 1)])
        let anchor = UUID()
        desk.offer(.recording, from: anchor, at: .page(CGRect(x: 0, y: 680, width: 400, height: 60)))
        desk.settle()
        #expect(desk.open == nil, "The row lies behind the tab bar")

        desk.offer(.recording, from: anchor, at: .page(CGRect(x: 0, y: 400, width: 400, height: 60)))
        desk.settle()
        #expect(desk.open?.edge == .top)
    }

    @Test func aTipTakesTheSideWithRoom() {
        let stage = TipStage(area: CGRect(x: 0, y: 60, width: 400, height: 640), room: 140)
        func edge(_ control: TipControl, y: CGFloat) -> Edge? {
            control.edge(of: CGRect(x: 100, y: y, width: 100, height: 40), on: stage)
        }
        #expect(edge(.recording, y: 400) == .top)
        #expect(edge(.recording, y: 100) == .bottom)
        #expect(edge(.favourite, y: 100) == .bottom)
        #expect(edge(.favourite, y: 600) == .top)
        // The playback controls stand above the note button, so its tip never takes that side.
        #expect(edge(.addNote, y: 300) == .bottom)
        #expect(edge(.addNote, y: 600) == nil)
    }

    @Test func theChronologyTipKeepsTheWholeLineAndHeadingFree() throws {
        let desk = try makeDesk([Self.tip("line", at: .composerLine, order: 1)])
        let anchor = UUID()
        let line = CGRect(x: 120, y: 205, width: 2, height: 480)
        desk.offer(.composerLine, from: anchor, at: .page(line, aboveLimit: 200))
        desk.settle()

        let open = try #require(desk.open)
        #expect(open.edge == .trailing)
        #expect(open.width < 400 - line.maxX)
        #expect(open.height < 2 * min(line.midY - 200, 700 - line.midY))
    }

    @Test func theArrowFacesTheControl() {
        let tip = Self.tip("timeline", at: .timeline, order: 1)
        let anchor = UUID()
        #expect(TipDesk.Open(tip: tip, anchor: anchor, edge: .leading).arrowEdge == .trailing)
        #expect(TipDesk.Open(tip: tip, anchor: anchor, edge: .trailing).arrowEdge == .leading)
        #expect(TipDesk.Open(tip: tip, anchor: anchor, edge: .bottom).arrowEdge == .top)
        #expect(TipDesk.Open(tip: tip, anchor: anchor, edge: .top).arrowEdge == .bottom)
    }

    @Test func theLargestTextStillFindsASide() {
        let stage = TipStage(area: CGRect(x: 0, y: 60, width: 400, height: 640), room: 2000)
        #expect(TipControl.addNote.edge(of: CGRect(x: 0, y: 200, width: 200, height: 60), on: stage) == .bottom)
    }

    // MARK: The back button tip

    @Test func theBackTipWaitsForAPageWithoutAnotherTip() throws {
        let desk = try makeDesk()
        let page = UUID()
        let back = UUID()
        let timeline = UUID()
        desk.offerBack(from: back, beside: .libraryEdit, frame: Self.backFrame)
        desk.offer(.libraryEdit, from: page, at: .bar(.bottom))
        desk.offer(.timeline, from: timeline, at: .bar(.leading))
        #expect(desk.open == nil, "The timeline is waiting")
        desk.settle()
        #expect(desk.open?.tip.id == "early")
        desk.close(timeline)
        desk.settle()
        #expect(desk.open == nil, "This opening belongs to the timeline")

        desk.withdrawBack(back)
        desk.withdraw(page)
        desk.offer(.libraryEdit, from: page, at: .bar(.bottom))
        desk.offerBack(from: back, beside: .libraryEdit, frame: Self.backFrame)
        desk.settle()
        #expect(desk.open?.tip.id == "page")
        desk.close(page)
        desk.settle()
        #expect(desk.open == nil, "This opening belongs to the page")

        desk.withdrawBack(back)
        desk.withdraw(page)
        desk.offer(.libraryEdit, from: page, at: .bar(.bottom))
        desk.offerBack(from: back, beside: .libraryEdit, frame: Self.backFrame)
        desk.settle()
        #expect(desk.open?.anchor == back, "An already-shown control leaves the turn to Back")
    }

    @Test func backNeedsAPlaceAndKeepsItsTurn() throws {
        let device = try defaults()
        let desk = try makeDesk(defaults: device)
        let anchor = UUID()
        desk.offerBack(from: anchor, beside: nil, frame: nil)
        desk.settle()
        #expect(desk.open == nil)
        #expect(desk.tip(at: .back) != nil)

        desk.offerBack(from: anchor, beside: nil, frame: Self.backFrame)
        desk.settle()
        let open = try #require(desk.open)
        #expect(open.tip.control == .back)
        #expect(open.arrowEdge == .top)
        #expect(open.backFrame == Self.backFrame)
        #expect(open.height == desk.stage.height(beside: Self.backFrame, edge: .bottom))

        desk.close(anchor)
        desk.withdrawBack(anchor)
        desk.offerBack(from: UUID(), beside: nil, frame: Self.backFrame)
        desk.settle()
        #expect(desk.open == nil)
        let next = try makeDesk(defaults: device)
        #expect(next.tip(at: .back) == nil)
    }

    @Test func backWithMissingGeometryStillWaitsAfterThePageTip() throws {
        let desk = try makeDesk()
        let anchor = UUID()
        desk.offerBack(from: anchor, beside: .libraryEdit, frame: nil)
        let page = UUID()
        desk.offer(.libraryEdit, from: page, at: .bar(.bottom))
        desk.settle()
        desk.close(page)
        desk.offerBack(from: anchor, beside: .libraryEdit, frame: Self.backFrame)
        desk.settle()
        #expect(desk.open == nil)
        #expect(desk.tip(at: .back) != nil)
    }

    @Test func backKeepsTheShownRecordFromAnEarlierInstallation() throws {
        let device = try defaults()
        device.set(true, forKey: "backTipShown")
        let desk = try makeDesk(defaults: device)
        #expect(desk.hasShown)
        #expect(desk.tip(at: .back) == nil)
        desk.showAgain()
        #expect(desk.tip(at: .back) != nil)
        #expect(!device.bool(forKey: "backTipShown"))
    }

    @Test func backPlaceUsesTheBarMarginAndBottom() {
        let bar = CGRect(x: 0, y: 0, width: 402, height: 54)
        let margins = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        #expect(BackTipPlace.frame(in: bar, margins: margins) == CGRect(x: 16, y: 0, width: 44, height: 54))
        #expect(BackTipPlace.frame(in: .zero, margins: margins) == nil)
        let displaced = UIEdgeInsets(top: 0, left: 100, bottom: 0, right: 16)
        #expect(BackTipPlace.frame(in: bar, margins: displaced) == nil)
    }

    @Test func anOpenTipClosesWhenItsControlLeavesTheFreeArea() throws {
        let desk = try makeDesk([Self.tip("row", at: .recording, order: 1)])
        let anchor = UUID()
        desk.offer(.recording, from: anchor, at: .page(CGRect(x: -1, y: 400, width: 100, height: 60)))
        desk.settle()
        #expect(desk.open == nil)
        desk.offer(.recording, from: anchor, at: .page(CGRect(x: 20, y: 400, width: 100, height: 60)))
        desk.settle()
        #expect(desk.open != nil)
        desk.offer(.recording, from: anchor, at: .page(CGRect(x: 20, y: 20, width: 100, height: 60)))
        #expect(desk.open == nil)
        #expect(desk.tip(at: .recording) == nil)
    }

    @Test func aMovingChartHoldsTheTipAndKeepsTheTurnOfItsPage() throws {
        let desk = try makeDesk([Self.early, Self.tip("line", at: .composerLine, order: 2)])
        let chart = UUID()
        let timeline = UUID()
        let line = CGRect(x: 200, y: 300, width: 2, height: 140)
        desk.offer(.composerLine, from: chart, at: .page(.zero))
        desk.settle()
        #expect(desk.open == nil, "A tip opened on a moving chart")

        desk.offer(.timeline, from: timeline, at: .bar(.leading))
        desk.settle()
        desk.close(timeline)
        desk.offer(.composerLine, from: chart, at: .page(line))
        desk.settle()
        #expect(desk.open == nil, "The end of a move is not a new opening of the page")

        desk.withdraw(chart)
        desk.offer(.composerLine, from: chart, at: .page(line))
        desk.settle()
        #expect(desk.open?.tip.id == "line")
        desk.offer(.composerLine, from: chart, at: .page(.zero))
        #expect(desk.open == nil, "The tip stayed over a moving chart")
    }

    @Test func aBarTipWaitsForItsFrameAndClosesWhenTheStageShrinks() throws {
        let desk = try makeDesk()
        let anchor = UUID()
        desk.offer(.libraryEdit, from: anchor, at: .bar(.bottom, frame: .zero))
        desk.settle()
        #expect(desk.open == nil)
        desk.offer(.libraryEdit, from: anchor, at: .bar(.bottom, frame: CGRect(x: 300, y: 80, width: 40, height: 40)))
        desk.settle()
        #expect(desk.open != nil)
        desk.stage = TipStage(area: CGRect(x: 0, y: 130, width: 400, height: 570), room: 140)
        #expect(desk.open == nil)
    }

    @Test func missingOrBrokenTipFileLeavesTheAppUsable() {
        #expect(ControlTip.load(from: nil).isEmpty)
        #expect(ControlTip.load(from: URL(fileURLWithPath: "/missing/Tips.json")).isEmpty)
    }

    @Test func theBubbleFitsBesideTheControl() {
        let stage = TipStage(area: CGRect(x: 0, y: 60, width: 400, height: 640), room: 140)
        let frame = CGRect(x: 100, y: 350, width: 100, height: 40)
        #expect(stage.height(beside: frame, edge: .bottom) < 310)
        #expect(stage.height(beside: frame, edge: .top) < 290)
        #expect(stage.height(beside: frame, edge: .leading) < 640)
    }

    // MARK: The file

    @Test func aNewTipNeedsOnlyAnEntry() throws {
        let file = """
            [{"id": "a", "control": "libraryEdit", "order": 1, "symbol": "star", "title": "A", "text": "One"},
             {"id": "b", "control": "libraryEdit", "order": 2, "symbol": "star", "title": "B", "text": "Two"}]
            """
        let desk = try makeDesk(try ControlTip.read(Data(file.utf8)))
        let anchor = UUID()
        desk.offer(.libraryEdit, from: anchor, at: .bar(.bottom))
        desk.settle()
        #expect(desk.open?.tip.title == "A")

        desk.close(anchor)
        desk.settle()
        #expect(desk.open == nil, "The second tip of a control waits for its next opening")
        desk.withdraw(anchor)
        desk.offer(.libraryEdit, from: anchor, at: .bar(.bottom))
        desk.settle()
        #expect(desk.open?.tip.title == "B")
    }

    @Test func theAppBundlesATipForEachControl() {
        let tips = ControlTip.bundled
        #expect(Set(tips.map(\.control)) == Set(TipControl.allCases))
        #expect(Set(tips.map(\.id)).count == tips.count)
        #expect(Set(tips.map(\.order)).count == tips.count)
        #expect(tips.min { $0.order < $1.order }?.control == .timeline)
        for tip in tips where tip.symbol != "fermata" {
            #expect(UIImage(systemName: tip.symbol) ?? UIImage(named: tip.symbol) != nil, "\(tip.symbol)")
        }
    }

    @Test func aLaunchCanSwitchTheTipsOff() throws {
        let hidden = TipDesk.forLaunch(arguments: ["-hideTips"], defaults: try defaults())
        #expect(hidden.tip(at: .libraryEdit) == nil)
        let back = UUID()
        hidden.isOnboarding = false
        hidden.offerBack(from: back, beside: .favourite, frame: Self.backFrame)
        hidden.settle()
        #expect(hidden.open == nil)
        let shown = TipDesk.forLaunch(arguments: [], defaults: try defaults())
        #expect(shown.tip(at: .libraryEdit) != nil)
    }

    @Test(arguments: ["-showTips", "-tipRules"])
    func theBackTipWalksCanShowOnlyBack(_ argument: String) throws {
        let desk = TipDesk.forLaunch(arguments: ["-resetServer", "-hideTips", argument], defaults: try defaults())
        let back = UUID()
        desk.isOnboarding = false
        desk.stage = TipStage(area: CGRect(x: 0, y: 60, width: 400, height: 640), room: 140)
        desk.offerBack(from: back, beside: .favourite, frame: Self.backFrame)
        desk.settle()
        #expect(desk.tip(at: .favourite) == nil)
        #expect(desk.open?.anchor == back)
    }
}
