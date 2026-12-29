import SwiftUI
import Testing
import UIKit

@testable import Klassik

private final class HandTicks: FrameTicks {
    private(set) var tick: (@MainActor (TimeInterval) -> Void)?
    func start(_ tick: @escaping @MainActor (TimeInterval) -> Void) { self.tick = tick }
    func stop() { tick = nil }
}

/// The way of the edge of unfolding rows.
struct RowEdgeTests {
    private static let frame: TimeInterval = 1 / 60
    private let limit = Motion.topSpeed(over: 128)

    /// The place of the edge at each frame, until it rests.
    private func run(_ edge: inout RowEdge, to target: CGFloat, frame: TimeInterval = Self.frame) -> [CGFloat] {
        var places = [edge.place]
        while !edge.rests(at: target, limit: limit), places.count < 1000 {
            edge.advance(by: frame, to: target, limit: limit)
            places.append(edge.place)
        }
        return places
    }

    @Test(arguments: [2, 3, 10, 30]) func noListOpensFasterThanTwoRows(rows: Int) {
        var edge = RowEdge(place: 0)
        let whole = CGFloat(rows) * 64
        var fastest: CGFloat = 0
        let reach = limit * CGFloat(Self.frame) + 0.001
        for _ in 0..<1000 where !edge.rests(at: whole, limit: limit) {
            let before = edge.place
            edge.advance(by: Self.frame, to: whole, limit: limit)
            #expect(edge.place >= before)
            #expect(edge.place - before <= reach)
            fastest = max(fastest, edge.speed)
        }
        #expect(edge.rests(at: whole, limit: limit))
        // Two rows and more all reach the limit.
        #expect(abs(fastest - limit) < limit * 0.01)
    }

    @Test func oneRowStaysBelowTheLimit() {
        var edge = RowEdge(place: 0)
        var fastest: CGFloat = 0
        for _ in 0..<1000 where !edge.rests(at: 64, limit: limit) {
            edge.advance(by: Self.frame, to: 64, limit: limit)
            fastest = max(fastest, edge.speed)
        }
        #expect(fastest > limit * 0.45 && fastest < limit * 0.55)
    }

    /// The speed belongs to the rest of the way, and not to the length of the list.
    @Test(arguments: [3, 10, 30]) func eachListSlowsDownAsTwoRowsDo(rows: Int) {
        func speeds(_ rows: Int) -> [CGFloat] {
            var edge = RowEdge(place: 0)
            var speeds: [CGFloat] = []
            let whole = CGFloat(rows) * 64
            for rest in [80, 60, 40, 20, 10, 5] as [CGFloat] {
                for _ in 0..<20_000 where whole - edge.place > rest {
                    edge.advance(by: 1 / 1000, to: whole, limit: limit)
                }
                speeds.append(edge.speed)
            }
            return speeds
        }
        for (speed, short) in zip(speeds(rows), speeds(2)) { #expect(abs(speed - short) < limit * 0.03) }
    }

    @Test func theCloseIsTheOpenBackwards() {
        var opening = RowEdge(place: 0)
        var closing = RowEdge(place: 512)
        let opened = run(&opening, to: 512)
        let closed = run(&closing, to: 0)
        #expect(opened.count == closed.count)
        for (down, up) in zip(opened, closed) { #expect(abs(down + up - 512) < 0.001) }
    }

    @Test func aNewTargetTurnsRoundFromThePresentPlaceAndSpeed() {
        var edge = RowEdge(place: 0)
        for _ in 0..<15 { edge.advance(by: Self.frame, to: 512, limit: limit) }
        let place = edge.place
        let speed = edge.speed
        edge.advance(by: 1 / 1000, to: 0, limit: limit)
        #expect(abs(edge.place - place) < 1)
        #expect(edge.speed > 0 && edge.speed < speed)
        let places = run(&edge, to: 0)
        #expect(places.allSatisfy { $0 >= 0 })
        #expect(edge.rests(at: 0, limit: limit))
    }

    @Test func aLateFrameMakesNoJump() {
        var edge = RowEdge(place: 0)
        for _ in 0..<20 { edge.advance(by: Self.frame, to: 640, limit: limit) }
        let place = edge.place
        edge.advance(by: 2, to: 640, limit: limit)
        #expect(edge.place - place <= limit / 30 + 0.001)
    }

    @Test func theFrameRateChangesNothing() {
        var slow = RowEdge(place: 0)
        var fast = RowEdge(place: 0)
        for _ in 0..<30 { slow.advance(by: 1 / 60, to: 512, limit: limit) }
        for _ in 0..<60 { fast.advance(by: 1 / 120, to: 512, limit: limit) }
        #expect(abs(slow.place - fast.place) < 0.5)
    }
}

/// The rows without a list. The test reports the height of each row that the list would build.
@MainActor struct UnfoldingTests {
    @MainActor private final class Stage {
        let ticks: HandTicks
        let rows: Unfolding
        var ids: [String]
        /// The heights that differ from the reference row of 64 points.
        var heights: [String: CGFloat] = [:]
        let limit = Motion.topSpeed(over: 128)

        init(count: Int, room: CGFloat) {
            let ticks = HandTicks()
            self.ticks = ticks
            let rows = Unfolding(ticks: ticks)
            rows.room = room
            self.rows = rows
            ids = (0..<count).map { "\($0)" }
        }

        var content: Unfolding.Rows { Unfolding.Rows(ids: ids, height: 64) }
        var shown: [String] { rows.shown(of: ids) }
        /// The way of the rows below, as the list lays it out.
        var edge: CGFloat { shown.reduce(0) { $0 + (rows.part(of: $1) ?? height($1)) } }

        func height(_ id: String) -> CGFloat { heights[id] ?? 64 }

        func toggle(reduceMotion: Bool = false) {
            rows.toggle(content, reduceMotion: reduceMotion)
            report()
        }

        func report() {
            for id in shown.prefix(40) { rows.measured(height(id), of: id) }
        }

        /// One frame. False: the motion ended.
        func frame() -> Bool {
            guard let tick = ticks.tick else { return false }
            tick(1 / 60)
            report()
            return ticks.tick != nil
        }

        /// Runs until the edge is at `place`. A motion that ends before fails the test.
        func run(to place: CGFloat) throws {
            while edge < place { try #require(frame()) }
        }

        /// Runs to the end. The edge never goes faster than the limit. Gives the last place on the way.
        func run() -> CGFloat {
            var place = edge
            var frames = 0
            while frame(), frames < 1000 {
                // A row of less than a point waits.
                #expect(abs(edge - place) <= limit / 60 + 1.01, "Frame \(frames): from \(place) to \(edge)")
                place = edge
                frames += 1
            }
            #expect(frames > 5 && frames < 1000)
            return place
        }
    }

    /// The last row comes out first. Only the top one is cut.
    @Test func theRowsComeOutFromUnderTheParentRow() throws {
        let stage = Stage(count: 4, room: 2000)
        stage.toggle()
        #expect(stage.shown.isEmpty)
        try stage.run(to: 80)
        #expect(stage.shown == ["2", "3"])
        #expect(stage.rows.part(of: "3") == nil)
        #expect(abs((stage.rows.part(of: "2") ?? 0) + 64 - stage.edge) < 0.001)
        #expect(abs(stage.run() - 256) < 2)
        #expect(stage.shown == stage.ids && stage.edge == 256)
        stage.toggle()
        #expect(stage.edge == 256)
        #expect(stage.run() < 2)
        #expect(stage.shown.isEmpty)
    }

    /// The limit belongs to the text size, and not to the rows that happen to be on the screen.
    @Test func tallRowsAreNotFasterThanLowOnes() {
        let stage = Stage(count: 12, room: 700)
        for id in stage.ids where id != "3" { stage.heights[id] = 128 }
        stage.toggle()
        _ = stage.run()
        stage.toggle()
        _ = stage.run()
        #expect(stage.shown.isEmpty)
    }

    @Test func onlyTheRowsInTheRoomMove() {
        let stage = Stage(count: 300, room: 500)
        stage.toggle()
        #expect(stage.run() < 513)
        #expect(stage.shown.count == 300)
        stage.toggle()
        #expect(stage.shown.count == 8)
    }

    /// The parent row stands at the end of the page.
    @Test func withoutRoomOneRowMoves() {
        let stage = Stage(count: 300, room: -20)
        stage.toggle()
        #expect(stage.run() < 65)
        #expect(stage.shown.count == 300)
    }

    /// The page scrolls up while the rows come out, so more of them must fill the screen.
    @Test func aScrollDuringTheOpeningBringsMoreRows() {
        let stage = Stage(count: 300, room: 500)
        stage.toggle()
        for _ in 0..<20 { #expect(stage.frame()) }
        stage.rows.room = 900
        #expect(stage.run() >= 899)
        #expect(stage.shown.count == 300)
    }

    /// The second set of rows goes back under the first one, and then all go under the parent row.
    @Test func aCloseDuringTheSecondWayTakesAllRowsBack() throws {
        let stage = Stage(count: 300, room: 500)
        stage.toggle()
        stage.rows.room = 900
        try stage.run(to: 600)
        #expect(stage.shown.first == "0")
        stage.toggle()
        #expect(stage.edge >= 600)
        #expect(stage.run() < 2)
        #expect(stage.shown.isEmpty)
    }

    /// A scroll while the rows go back shows the rows below, which follow the edge.
    @Test func aScrollDuringTheCloseChangesNothing() {
        let stage = Stage(count: 300, room: 500)
        stage.toggle()
        _ = stage.run()
        stage.toggle()
        for _ in 0..<10 { #expect(stage.frame()) }
        stage.rows.room = 900
        #expect(stage.run() < 2)
    }

    @Test(arguments: [true, false]) func newRowsOnTheWayKeepTheEdge(opens: Bool) {
        let stage = Stage(count: 6, room: 2000)
        stage.toggle()
        if !opens {
            _ = stage.run()
            stage.toggle()
        }
        for _ in 0..<15 { #expect(stage.frame()) }
        // One row comes, and later most of them go. Then the rows are lower than the way to the edge.
        for ids in [["new"] + stage.ids, ["0"]] {
            let place = stage.edge
            stage.ids = ids
            stage.rows.change(to: stage.content)
            stage.report()
            #expect(abs(stage.edge - place) < 1.01)
        }
        #expect(abs(stage.run() - (opens ? 64 : 0)) < 2)
        #expect(stage.shown == (opens ? ["0"] : []))
    }

    /// A title that wraps after a lookup, or a new text size.
    @Test func aNewHeightOnTheWayKeepsTheEdge() {
        let stage = Stage(count: 6, room: 2000)
        stage.toggle()
        for _ in 0..<20 { #expect(stage.frame()) }
        let place = stage.edge
        for id in stage.ids { stage.heights[id] = 90 }
        stage.report()
        #expect(abs(stage.edge - place) < 1.01)
        #expect(abs(stage.run() - 540) < 2)
    }

    @Test func reduceMotionFadesTheRowsInTheirPlace() {
        let stage = Stage(count: 5, room: 500)
        stage.toggle(reduceMotion: true)
        #expect(stage.shown == stage.ids && stage.rows.opacity == 0)
        #expect(stage.frame())
        #expect(stage.rows.opacity > 0 && stage.rows.opacity < 1)
        #expect(stage.edge == 320)
        for _ in 0..<100 where stage.frame() {}
        #expect(stage.rows.opacity == 1)
        stage.toggle(reduceMotion: true)
        #expect(stage.frame())
        #expect(stage.shown == stage.ids && stage.rows.opacity < 1)
        for _ in 0..<100 where stage.frame() {}
        #expect(stage.shown.isEmpty)
    }

    @Test func reduceMotionDuringAMotionEndsIt() {
        let stage = Stage(count: 5, room: 500)
        stage.toggle()
        #expect(stage.frame())
        stage.rows.settle()
        #expect(stage.ticks.tick == nil)
        #expect(stage.shown == stage.ids && stage.edge == 320)
    }
}

/// The rows as links in a system list, frame by frame.
@MainActor struct UnfoldingListTests {
    private struct Item: Identifiable {
        let id: String
        let height: CGFloat
    }

    @MainActor private final class Frames {
        var parent = CGRect.null
        var next = CGRect.null
        var last = CGRect.null
    }

    private static let height: CGFloat = 44
    private static let padding: CGFloat = 10

    private struct Stage: View {
        let rows: Unfolding
        let items: [Item]
        let frames: Frames

        var body: some View {
            GeometryReader { page in
                NavigationStack {
                    List {
                        Text("Nocturnes")
                            .frame(maxWidth: .infinity, minHeight: UnfoldingListTests.height)
                            .onGeometryChange(for: CGRect.self) {
                                $0.frame(in: .global)
                            } action: {
                                frames.parent = $0
                                rows.room = page.frame(in: .global).maxY + page.safeAreaInsets.bottom - $0.maxY
                            }
                            .listRowInsets(EdgeInsets())
                        ForEach(rows.shown(of: items)) { Row(rows: rows, item: $0) }
                        Text("Next")
                            .frame(maxWidth: .infinity, minHeight: UnfoldingListTests.height)
                            .onGeometryChange(for: CGRect.self) {
                                $0.frame(in: .global)
                            } action: {
                                frames.next = $0
                            }
                            .listRowInsets(EdgeInsets())
                        NavigationLink(value: "plain") {
                            Text("Plain").frame(minHeight: UnfoldingListTests.height)
                        }
                        .listRowInsets(UnfoldingListTests.insets(UnfoldingListTests.padding))
                        Text("Last")
                            .onGeometryChange(for: CGRect.self) {
                                $0.frame(in: .global)
                            } action: {
                                frames.last = $0
                            }
                            .listRowInsets(EdgeInsets())
                    }
                    .listStyle(.plain)
                    .environment(\.defaultMinListRowHeight, 0)
                }
            }
        }
    }

    private struct Row: View {
        let rows: Unfolding
        let item: Item

        var body: some View {
            let inset = rows.part(of: item.id) == nil ? UnfoldingListTests.padding : 0
            NavigationLink(value: item.id) {
                UnfoldingLabel(rows: rows, id: item.id, padding: UnfoldingListTests.padding) {
                    Text(verbatim: "Nocturne \(item.id)").frame(minHeight: item.height)
                }
            }
            .unfoldingLink(rows, id: item.id)
            .listRowInsets(UnfoldingListTests.insets(inset))
        }
    }

    private static func insets(_ vertical: CGFloat) -> EdgeInsets {
        EdgeInsets(top: vertical, leading: 0, bottom: vertical, trailing: 0)
    }

    private static func cells(in view: UIView) -> [UICollectionViewCell] {
        view.subviews.flatMap { ($0 as? UICollectionViewCell).map { [$0] } ?? cells(in: $0) }
    }

    private func settled(_ window: UIWindow, until isDone: () -> Bool) async throws -> Bool {
        for _ in 0..<100 {
            window.layoutIfNeeded()
            if isDone() { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// The row below moves with the edge in each frame, the parent row stays, and no cell runs a motion of its own.
    /// At rest each row is as high as a plain link of the system.
    @Test(arguments: [[44, 44], [44, 88, 44, 66, 44]] as [[CGFloat]])
    func theRowBelowMovesWithTheEdge(heights: [CGFloat]) async throws {
        let ticks = HandTicks()
        let rows = Unfolding(ticks: ticks)
        let frames = Frames()
        let items = heights.enumerated().map { Item(id: "\($0)", height: $1) }
        let content = Unfolding.Rows(ids: items.map(\.id), height: Self.height + 2 * Self.padding)
        let window = try show(rows, items: items, frames: frames)
        defer { window.isHidden = true }
        // The bars move the page after its first layout, so the places count only when they repeat.
        var before = CGRect.null
        let isShown = try await settled(window) {
            let stands = !frames.parent.isNull && !frames.next.isNull && frames.last == before
            before = frames.last
            return stands && !before.isNull
        }
        #expect(isShown)
        let parent = frames.parent
        let plain = frames.last.minY - frames.next.maxY
        for opens in [true, false] {
            rows.toggle(content, reduceMotion: false)
            #expect(rows.isOpen == opens)
            var frame = 0
            while let tick = ticks.tick, frame < 200 {
                tick(1 / 60)
                frame += 1
                var visible: CGFloat = 0
                // A list rounds each row to a pixel.
                let isAtEdge = try await settled(window) {
                    visible = rows.shown(of: items).reduce(CGFloat.zero) {
                        $0 + (rows.part(of: $1.id) ?? $1.height + 2 * Self.padding)
                    }
                    return abs(frames.next.minY - parent.maxY - visible) < 1.5
                }
                let cells = Self.cells(in: window).map(\.frame.height)
                try #require(
                    isAtEdge,
                    """
                    Frame \(frame): the row below stands at \(frames.next.minY), the edge at \(parent.maxY + visible). \
                    The parent row moved from \(parent) to \(frames.parent). Cells: \(cells)
                    """)
                #expect(abs(frames.parent.minY - parent.minY) < 0.5)
                let moving = Self.cells(in: window).filter { $0.layer.animationKeys()?.isEmpty == false }
                #expect(moving.isEmpty, "Frame \(frame): the list animates \(moving.count) cells")
            }
            #expect(frame > 10 && frame < 200, "The motion took \(frame) frames")
            #expect(rows.shown(of: items).count == (opens ? items.count : 0))
            let whole = opens ? heights.reduce(0) { $0 + $1 - Self.height + plain } : 0
            #expect(abs(frames.next.minY - parent.maxY - whole) < 1.5)
        }
    }

    private func show(_ rows: Unfolding, items: [Item], frames: Frames) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        window.rootViewController = UIHostingController(rootView: Stage(rows: rows, items: items, frames: frames))
        window.isHidden = false
        return window
    }
}
