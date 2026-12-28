import SwiftUI
import Testing
import UIKit

@testable import Klassik

/// The way of the edge of unfolding rows.
struct RowSlideTests {
    private static let frame: TimeInterval = 1 / 60

    private func slide(rows: Int, height: CGFloat = 64, room: CGFloat = 2000, opens: Bool = true) throws -> RowSlide {
        try #require(RowSlide(heights: Array(repeating: height, count: rows), room: room, opens: opens))
    }

    /// The place of the edge at each frame, until it rests.
    private func run(_ slide: inout RowSlide, frame: TimeInterval = Self.frame) -> [CGFloat] {
        var places = [slide.opened]
        while !slide.isAtRest, places.count < 1000 {
            slide.advance(by: frame)
            places.append(slide.opened)
        }
        return places
    }

    private var limit: CGFloat { Motion.topSpeed(over: 128) }

    @Test(arguments: [2, 3, 10, 30]) func noListOpensFasterThanTwoRows(rows: Int) throws {
        var slide = try slide(rows: rows)
        var fastest: CGFloat = 0
        while !slide.isAtRest {
            let before = slide.opened
            slide.advance(by: Self.frame)
            #expect(slide.opened >= before)
            #expect(slide.opened - before <= limit * Self.frame + 0.001)
            fastest = max(fastest, slide.speed)
        }
        // Two rows and more all reach the limit.
        #expect(abs(fastest - limit) < limit * 0.01)
    }

    /// The speed belongs to the rest of the way, and not to the length of the list.
    @Test(arguments: [3, 10, 30]) func eachListSlowsDownAsTwoRowsDo(rows: Int) throws {
        func speeds(_ rows: Int) throws -> [CGFloat] {
            var slide = try slide(rows: rows)
            var speeds: [CGFloat] = []
            let whole = CGFloat(rows) * 64
            for rest in [80, 60, 40, 20, 10, 5] as [CGFloat] {
                while whole - slide.opened > rest { slide.advance(by: 1 / 1000) }
                speeds.append(slide.speed)
            }
            return speeds
        }
        for (speed, short) in zip(try speeds(rows), try speeds(2)) { #expect(abs(speed - short) < limit * 0.03) }
    }

    @Test func theCloseIsTheOpenBackwards() throws {
        var opening = try slide(rows: 8)
        var closing = try slide(rows: 8, opens: false)
        let opened = run(&opening)
        let closed = run(&closing)
        #expect(opened.count == closed.count)
        for (down, up) in zip(opened, closed) { #expect(abs(down + up - 512) < 0.001) }
    }

    @Test func aSecondTapTurnsRoundFromThePresentPlaceAndSpeed() throws {
        var slide = try slide(rows: 8)
        for _ in 0..<15 { slide.advance(by: Self.frame) }
        let place = slide.opened
        let speed = slide.speed
        slide.opens = false
        #expect(slide.opened == place)
        #expect(slide.speed == speed)
        slide.advance(by: 1 / 1000)
        #expect(abs(slide.opened - place) < 1)
        #expect(slide.speed > 0 && slide.speed < speed)
        #expect(run(&slide).allSatisfy { $0 >= 0 })
        #expect(slide.isAtRest)
    }

    /// The last row comes out first, with its lower edge ahead, and the visible parts always fill the opening.
    @Test func theRowsComeOutFromUnderTheParentRow() throws {
        var slide = try slide(rows: 4)
        #expect(slide.indices.isEmpty)
        while slide.opened < 80 { slide.advance(by: Self.frame) }
        #expect(slide.indices == 2..<4)
        #expect(slide.visibleHeight(of: 3) == 64)
        #expect(slide.visibleHeight(of: 1) == 0)
        while !slide.isAtRest {
            let visible = (0..<4).map(slide.visibleHeight)
            #expect(abs(visible.reduce(0, +) - slide.opened) < 0.001)
            slide.advance(by: Self.frame)
        }
        #expect(slide.indices == 0..<4)
    }

    @Test func onlyTheRowsInTheRoomMove() throws {
        let slide = try slide(rows: 100, room: 500)
        #expect(slide.heights.count == 8)
        #expect(RowSlide(heights: [64, 64], room: 0, opens: true) == nil)
        #expect(RowSlide(heights: [], room: 500, opens: true) == nil)
    }

    @Test func aLateFrameMakesNoJump() throws {
        var slide = try slide(rows: 10)
        for _ in 0..<20 { slide.advance(by: Self.frame) }
        let place = slide.opened
        slide.advance(by: 2)
        #expect(slide.opened - place <= limit / 30 + 0.001)
    }

    @Test func theFrameRateChangesNothing() throws {
        var slow = try slide(rows: 8)
        var fast = try slide(rows: 8)
        for _ in 0..<30 { slow.advance(by: 1 / 60) }
        for _ in 0..<60 { fast.advance(by: 1 / 120) }
        #expect(abs(slow.opened - fast.opened) < 0.5)
    }
}

/// The rows in a system list, frame by frame.
@MainActor struct UnfoldingRowsTests {
    private struct Item: Identifiable {
        let id: Int
    }

    private final class HandTicks: FrameTicks {
        private(set) var tick: (@MainActor (TimeInterval) -> Void)?
        func start(_ tick: @escaping @MainActor (TimeInterval) -> Void) { self.tick = tick }
        func stop() { tick = nil }
    }

    @MainActor private final class Frames {
        var parent = CGRect.null
        var next = CGRect.null
    }

    private static let height: CGFloat = 64

    private struct Stage: View {
        let rows: Unfolding
        let items: [Item]
        let frames: Frames

        var body: some View {
            GeometryReader { page in
                List {
                    Text("Nocturnes")
                        .frame(maxWidth: .infinity, minHeight: UnfoldingRowsTests.height)
                        .background { UnfoldingMeasure(rows: rows, items: items, page: page, inset: 0) { row($0) } }
                        .onGeometryChange(for: CGRect.self) {
                            $0.frame(in: .global)
                        } action: {
                            frames.parent = $0
                        }
                        .listRowInsets(EdgeInsets())
                    ForEach(Array(items.enumerated())[rows.indices(of: items.count)], id: \.element.id) { index, item in
                        UnfoldingRow(rows: rows, index: index) { row(item) }
                            .listRowInsets(EdgeInsets())
                    }
                    Text("Next")
                        .frame(maxWidth: .infinity, minHeight: UnfoldingRowsTests.height)
                        .onGeometryChange(for: CGRect.self) {
                            $0.frame(in: .global)
                        } action: {
                            frames.next = $0
                        }
                        .listRowInsets(EdgeInsets())
                }
                .listStyle(.plain)
                .environment(\.defaultMinListRowHeight, 0)
            }
        }

        private func row(_ item: Item) -> some View {
            Text(verbatim: "Nocturne \(item.id)").frame(maxWidth: .infinity, minHeight: UnfoldingRowsTests.height)
        }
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
    @Test(arguments: [2, 5]) func theRowBelowMovesWithTheEdge(count: Int) async throws {
        let ticks = HandTicks()
        let rows = Unfolding(ticks: ticks)
        let frames = Frames()
        let window = try show(rows, count: count, frames: frames)
        defer { window.isHidden = true }
        let isShown = try await settled(window) { !frames.parent.isNull && !frames.next.isNull }
        #expect(isShown)
        let parent = frames.parent
        for opens in [true, false] {
            rows.toggle(reduceMotion: false)
            #expect(rows.isOpen == opens)
            let isMeasured = try await settled(window) { ticks.tick != nil }
            #expect(isMeasured, "The rows were not measured")
            var frame = 0
            while let tick = ticks.tick, frame < 200 {
                tick(1 / 60)
                frame += 1
                let visible = rows.indices(of: count).reduce(CGFloat.zero) {
                    $0 + (rows.visibleHeight(of: $1) ?? Self.height)
                }
                // A list rounds each row to a pixel.
                let isAtEdge = try await settled(window) { abs(frames.next.minY - parent.maxY - visible) < 1.5 }
                #expect(
                    isAtEdge,
                    "Frame \(frame): the row below stands at \(frames.next.minY), the opening is \(visible)")
                #expect(abs(frames.parent.minY - parent.minY) < 0.5)
                let moving = Self.cells(in: window).filter { $0.layer.animationKeys()?.isEmpty == false }
                #expect(moving.isEmpty, "Frame \(frame): the list animates \(moving.count) cells")
            }
            #expect(frame > 10 && frame < 200, "The motion took \(frame) frames")
            #expect(rows.indices(of: count).count == (opens ? count : 0))
        }
    }

    @Test func aLongListBuildsOnlyTheRowsOnTheScreenUntilItStands() async throws {
        let ticks = HandTicks()
        let rows = Unfolding(ticks: ticks)
        let window = try show(rows, count: 300, frames: Frames())
        defer { window.isHidden = true }
        rows.toggle(reduceMotion: false)
        let isMeasured = try await settled(window) { ticks.tick != nil }
        #expect(isMeasured, "The rows were not measured")
        var most = 0
        while let tick = ticks.tick {
            most = max(most, rows.indices(of: 300).count)
            tick(1 / 60)
        }
        #expect(most > 2)
        #expect(CGFloat(most - 1) * Self.height < window.bounds.height)
        #expect(rows.indices(of: 300) == 0..<300)
    }

    @Test func reduceMotionMovesNoRow() {
        let ticks = HandTicks()
        let rows = Unfolding(ticks: ticks)
        rows.toggle(reduceMotion: true)
        #expect(rows.isOpen && !rows.isMeasuring && ticks.tick == nil)
        #expect(rows.indices(of: 5) == 0..<5)
        #expect(rows.visibleHeight(of: 0) == nil)
        rows.toggle(reduceMotion: true)
        #expect(rows.indices(of: 5).isEmpty)
    }

    /// A tap before the first frame, and new rows during the motion.
    @Test func anEarlySecondTapAndNewRowsEndAtTheirPlace() {
        let ticks = HandTicks()
        let rows = Unfolding(ticks: ticks)
        rows.toggle(reduceMotion: false)
        rows.toggle(reduceMotion: false)
        #expect(!rows.isOpen && !rows.isMeasuring && rows.indices(of: 3).isEmpty)
        rows.toggle(reduceMotion: false)
        for index in 0..<3 { rows.measured(64, of: index, among: 3, room: 500) }
        #expect(ticks.tick != nil)
        rows.settle()
        #expect(ticks.tick == nil)
        #expect(rows.isOpen && rows.indices(of: 4) == 0..<4)
    }

    private func show(_ rows: Unfolding, count: Int, frames: Frames) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        window.rootViewController = UIHostingController(
            rootView: Stage(rows: rows, items: (0..<count).map { Item(id: $0) }, frames: frames))
        window.isHidden = false
        return window
    }
}
