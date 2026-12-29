import CoreGraphics
import Foundation
import SwiftUI
import Testing

@testable import Klassik

/// The picture of the Chronology: where the camera rests, what a drag reaches there, and how each mark is inked.
@MainActor struct ChronologyCameraTests {
    private static let size = CGSize(width: 359, height: 540)
    private static let rowHeight: CGFloat = 26

    /// Composers born a year apart whose lives all overlap.
    private static func crowd(_ count: Int) -> Chronology {
        let names = (0..<count).map { "Crowd \(String(format: "%02d", $0))" }
        let facts = Dictionary(
            uniqueKeysWithValues: names.enumerated().map {
                ($1, ChronologyTests.person($1, 1800 + $0, 1850 + $0))
            })
        let index = WorkIndex(
            songs: names.enumerated().map { EnrichmentTests.song("crowd\($0)", composer: $1, work: "Sonata") })
        return Chronology(index: index, facts: { facts[$0] }, year: { _ in 1840 }, now: 2026)
    }

    private static func rest(_ chronology: Chronology, on lane: Int?) -> ChronologyCamera {
        chronology.camera(on: lane.map { chronology.composers[$0] }, size: size, rowHeight: rowHeight)
    }

    /// What a drag reaches that begins at the composer in the middle.
    private static func reach(_ chronology: Chronology, on lane: Int) -> ChronologyReach {
        chronology.reach(from: 0, inOverview: false, camera: rest(chronology, on: lane))
    }

    // MARK: The places to rest

    @Test func aReleaseBringsThatComposerToTheMiddleAndFitsTheirLife() {
        let chronology = Self.crowd(25)
        let scrub = Self.reach(chronology, on: 12)
        let lane = scrub.lane(after: 30)
        #expect(lane == 14)
        let camera = Self.rest(chronology, on: 14)
        #expect(abs(camera.x(14) - camera.middle) < 0.001)
        // The life fills the chart, at the same heights as the rows of works.
        let scale = chronology.scale(of: chronology.composers[14], height: Self.size.height, rowHeight: Self.rowHeight)
        for year in [1814, 1840, 1864] { #expect(abs(camera.y(year) - scale.y(year)) < 0.001) }
    }

    @Test func aMoveKeepsTheWayBetweenLanesAndZoomsOnlyTheYears() {
        let chronology = ChronologyTests.chronology
        let bach = Self.rest(chronology, on: 2)
        let mendelssohn = Self.rest(chronology, on: 5)
        #expect(bach.pitch == mendelssohn.pitch)
        #expect(bach.left == mendelssohn.left)
        #expect(bach.right == mendelssohn.right)
        // Bach lived 65 years, Mendelssohn 38.
        #expect(bach.yearPitch < mendelssohn.yearPitch)
    }

    @Test func theOverviewShowsEveryLifeFromTheTopToTheBottom() {
        let chronology = ChronologyTests.chronology
        let camera = Self.rest(chronology, on: nil)
        #expect(camera.y(1668) == 0)
        #expect(abs(camera.y(2031) - Self.size.height) < 0.001)
        #expect(chronology.lanes(in: camera) == Array(chronology.composers.indices))
    }

    @Test func aChartWithoutRoomOrComposersStaysFinite() {
        let empty = Chronology(index: WorkIndex(songs: []), facts: { _ in nil }, year: { _ in nil }, now: 2026)
        let flat = ChronologyTests.chronology
        for camera in [
            empty.camera(on: nil, size: Self.size, rowHeight: Self.rowHeight),
            flat.camera(on: nil, size: .zero, rowHeight: Self.rowHeight),
            flat.camera(on: flat.composers[0], size: .zero, rowHeight: Self.rowHeight),
        ] {
            #expect(camera.x(1).isFinite)
            #expect(camera.y(1800).isFinite)
        }
    }

    @Test func theTipPointsAtTheFocusOrTheFirstLineOfTheOverview() throws {
        let chronology = Self.crowd(25)
        for lane in [nil, 0, 12, 24] {
            let focus = lane.map { chronology.composers[$0] }
            let camera = Self.rest(chronology, on: lane)
            let pose = chronology.pose(at: camera, focus: focus, lastOpened: nil, picked: nil)
            let line = try #require(chronology.tipLine(in: pose, focus: focus))
            let composer = chronology.composers[lane ?? 0]
            #expect(abs(line.midX - camera.x(lane ?? 0)) < 0.001)
            #expect(abs(line.minY - camera.y(composer.born)) < 0.001)
            #expect(abs(line.maxY - camera.y(composer.end(now: chronology.now))) < 0.001)
            #expect(CGRect(origin: .zero, size: Self.size).contains(line))
        }
        let empty = Chronology(index: WorkIndex(songs: []), facts: { _ in nil }, year: { _ in nil }, now: 2026)
        let camera = empty.camera(on: nil, size: Self.size, rowHeight: Self.rowHeight)
        let pose = empty.pose(at: camera, focus: nil, lastOpened: nil, picked: nil)
        #expect(empty.tipLine(in: pose, focus: nil) == nil)
    }

    // MARK: What a drag reaches

    @Test func sevenLinesShowOnEachSideAndTheLastIsAtMost84PointsAway() {
        let chronology = Self.crowd(25)
        let reach = Self.reach(chronology, on: 12)
        #expect(reach.lanes == Array(5...19))
        #expect(reach.lane(after: 0) == 12)
        #expect(reach.lane(after: 84) == 19)
        #expect(reach.lane(after: -84) == 5)
        #expect(reach.lane(after: 83) == 18)
        #expect(reach.lane(after: -83) == 6)
    }

    @Test func nearAnEndTheOtherSideStillShowsSevenLines() {
        let chronology = Self.crowd(25)
        #expect(Self.reach(chronology, on: 0).lanes == Array(0...7))
        #expect(Self.reach(chronology, on: 0).lane(after: -84) == 0)
        #expect(Self.reach(chronology, on: 3).lanes == Array(0...10))
        #expect(Self.reach(chronology, on: 3).lane(after: -36) == 0)
        #expect(Self.reach(chronology, on: 24).lanes == Array(17...24))
        #expect(Self.reach(chronology, on: 24).lane(after: 84) == 24)
    }

    @Test func fewComposersGiveAShortWay() {
        #expect(Self.reach(Self.crowd(1), on: 0).lane(after: 40) == 0)
        let two = Self.reach(Self.crowd(2), on: 1)
        #expect(two.lane(after: -12) == 0)
        #expect(two.lane(after: 12) == 1)
    }

    /// A line far away in time stands outside the years on the screen, so a drag passes over it.
    @Test func aDragReachesOnlyLinesOnTheScreen() {
        let chronology = ChronologyTests.chronology
        // Mendelssohn: Beethoven, Chopin and Brahms show. Mozart died before, Pärt was born after.
        let names = Self.reach(chronology, on: 5).lanes.map { chronology.composers[$0].name }
        #expect(names == ["Ludwig van Beethoven", "Felix Mendelssohn", "Frédéric Chopin", "Johannes Brahms"])
    }

    @Test func inTheOverviewADragBeginsAtTheLineUnderTheFinger() {
        let chronology = Self.crowd(25)
        let camera = Self.rest(chronology, on: nil)
        let reach = chronology.reach(from: camera.x(10) + 1, inOverview: true, camera: camera)
        #expect(reach.lane(after: 0) == 10)
        // A line takes three quarters of the space between two lines.
        #expect(reach.lane(after: camera.pitch * 0.76) == 11)
        #expect(reach.lane(after: -camera.pitch * 0.76) == 9)
        #expect(reach.lane(after: camera.pitch * 0.74) == 10)
    }

    // MARK: The pose

    @Test func onlyThePickedInkChangesWhileAFingerScrubs() {
        let chronology = Self.crowd(5)
        let camera = Self.rest(chronology, on: 2)
        func pose(_ picked: Int?) -> ChronologyPose {
            chronology.pose(at: camera, focus: chronology.composers[2], lastOpened: nil, picked: picked)
        }
        let still = pose(nil)
        let scrubbed = pose(4)
        #expect(scrubbed.camera == still.camera)
        #expect(scrubbed.overview == still.overview)
        #expect((0..<4).allSatisfy { scrubbed.ink(of: $0) == still.ink(of: $0) })
        #expect(still.ink(of: 4).picked == 0)
        #expect(scrubbed.ink(of: 4).picked == 1)
    }

    @Test func whoeverElseLivesInTheWindowIsDim() {
        let chronology = ChronologyTests.chronology
        let mendelssohn = chronology.composers[5]
        let camera = Self.rest(chronology, on: 5)
        let pose = chronology.pose(at: camera, focus: mendelssohn, lastOpened: nil, picked: nil)
        // Brahms lived then, but was not active yet.
        #expect(pose.ink(of: 7).dim == 1)
        #expect(pose.ink(of: 6).dim == 0)
        #expect(pose.ink(of: 5) == .init(focus: 1, picked: 0, dim: 0))
        // The overview dims nobody and marks the composer last opened.
        let overview = chronology.pose(at: camera, focus: nil, lastOpened: "Felix Mendelssohn", picked: nil)
        #expect(overview.overview == 1)
        #expect(chronology.composers.indices.allSatisfy { overview.ink(of: $0).dim == 0 })
        #expect(chronology.composers.indices.filter { overview.ink(of: $0).focus == 1 } == [5])
    }

    /// All, a composer, another one, and All again.
    nonisolated private static let moves: [(Int?, Int?)] = [(nil, 5), (5, nil), (2, 6), (6, 2)]

    private static func pose(_ chronology: Chronology, on lane: Int?) -> ChronologyPose {
        let focus = lane.map { chronology.composers[$0] }
        return chronology.pose(at: rest(chronology, on: lane), focus: focus, lastOpened: nil, picked: nil)
    }

    /// The places that the listener sees move: each lane, and the years at the top, the middle and the bottom.
    private static func marks(_ camera: ChronologyCamera, of chronology: Chronology) -> [CGFloat] {
        chronology.composers.indices.map(camera.x) + [1668, 1850, 2031].map(camera.y)
    }

    /// A slide that is ahead of the zoom shows as two motions.
    @Test(arguments: ChronologyCameraTests.moves) func theSlideAndTheZoomAreAlwaysEquallyFar(from: Int?, to: Int?) {
        let chronology = ChronologyTests.chronology
        let start = Self.pose(chronology, on: from)
        let end = Self.pose(chronology, on: to)
        let first = Self.marks(start.camera, of: chronology)
        let last = Self.marks(end.camera, of: chronology)
        for share in [0.1, 0.25, 0.5, 0.75, 0.9] {
            var way = end - start
            way.scale(by: share)
            let camera = (start + way).camera
            for (index, mark) in Self.marks(camera, of: chronology).enumerated() {
                let place = first[index] + (last[index] - first[index]) * CGFloat(share)
                #expect(abs(mark - place) < 0.001)
            }
        }
    }

    /// A new place on the way: the marks go on from where they are, at their speed, and still move as one.
    @Test(arguments: ChronologyCameraTests.moves) func anInterruptedMoveStaysOneMotion(from: Int?, to: Int?) {
        let chronology = ChronologyTests.chronology
        var pose = Self.pose(chronology, on: from)
        var speed = ChronologyPose.zero
        var marks = Self.marks(pose.camera, of: chronology)
        var speeds = marks.map { _ in CGFloat.zero }
        // The second target comes while the first motion is fast.
        for (lane, frames) in [(to, 6), (3, 60)] as [(Int?, Int)] {
            let target = Self.pose(chronology, on: lane)
            let ends = Self.marks(target.camera, of: chronology)
            for _ in 0..<frames {
                Motion.spring.update(value: &pose, velocity: &speed, target: target, deltaTime: 1 / 60)
                for index in marks.indices {
                    // Each mark on a spring of its own, from the same start to the same end.
                    Motion.spring.update(
                        value: &marks[index], velocity: &speeds[index], target: ends[index], deltaTime: 1 / 60)
                }
                for (shown, alone) in zip(Self.marks(pose.camera, of: chronology), marks) {
                    #expect(abs(shown - alone) < 0.01)
                }
            }
        }
    }

    /// A sync or a lookup adds a composer during a glide. The lanes of the glide stay those of its start.
    @Test func newFactsWaitUntilTheChartRests() {
        let old = Self.crowd(5)
        let new = Self.crowd(6)
        let newest = Self.crowd(7)
        var facts = ChronologyFacts()
        #expect(facts.shown(new).composers.count == 6)
        facts.chart(rests: false, latest: old)
        #expect(facts.shown(new).composers.map(\.name) == old.composers.map(\.name))
        // A new target or a finger on the way is still the same motion.
        facts.chart(rests: false, latest: new)
        #expect(facts.shown(newest).composers.count == 5)
        facts.chart(rests: true, latest: newest)
        #expect(facts.shown(newest).composers.count == 7)
    }

    /// At this width the overview has no room for its lines.
    @Test func aDragOnAChartWithoutWidthPicksALine() {
        let chronology = Self.crowd(5)
        let width = Chronology.Chart.gutter + Chronology.Chart.overviewInset
        for size in [CGSize(width: width, height: 540), .zero] {
            let camera = chronology.camera(on: nil, size: size, rowHeight: Self.rowHeight)
            let lane = chronology.reach(from: 0, inOverview: true, camera: camera).lane(after: 30)
            #expect(lane.map { chronology.composers.indices.contains($0) } ?? true)
        }
    }

    /// SwiftUI moves the picture through these operations.
    @Test func aPoseIsHalfWayBetweenTwoPlaces() {
        let chronology = Self.crowd(5)
        let from = chronology.pose(
            at: Self.rest(chronology, on: 1), focus: chronology.composers[1], lastOpened: nil, picked: nil)
        let to = chronology.pose(
            at: Self.rest(chronology, on: 3), focus: chronology.composers[3], lastOpened: nil, picked: nil)
        var way = to - from
        way.scale(by: 0.5)
        let half = from + way
        #expect(abs(half.camera.x(2) - half.camera.middle) < 0.001)
        #expect(half.ink(of: 1).focus == 0.5)
        #expect(half.ink(of: 3).focus == 0.5)
        #expect((ChronologyPose.zero + to) == to)
        #expect((to - to).magnitudeSquared == 0)
    }

    @Test func aCaughtPoseKeepsTheInkAndWorkFadeAtTheirDisplayedValues() {
        let chronology = Self.crowd(5)
        let from = chronology.pose(
            at: Self.rest(chronology, on: 1), focus: chronology.composers[1], lastOpened: nil, picked: nil)
        let to = chronology.pose(
            at: Self.rest(chronology, on: 3), focus: chronology.composers[3], lastOpened: nil, picked: nil)
        var way = to - from
        way.scale(by: 0.25)
        let shown = from + way
        var scrub = ChronologyScrub()
        let reach = chronology.reach(from: shown.camera.middle, inOverview: false, camera: shown.camera)
        scrub.begin(reach, names: chronology.composers.map(\.name), at: shown, moving: true)
        let caught = (scrub.held ?? to).picking(2)
        #expect(caught.camera == shown.camera)
        #expect(caught.overview == shown.overview)
        #expect(caught.ink(of: 1) == shown.ink(of: 1))
        #expect(caught.ink(of: 2).picked == 1)
        #expect(caught.workLane == 1)
        #expect(caught.workOpacity == 0.5)
        way = to - from
        way.scale(by: 0.5)
        #expect((from + way).workLane == nil)
    }

    @Test func aTapDuringAMoveUsesTheDisplayedLaneAndYear() {
        let chronology = Self.crowd(5)
        let focus = chronology.composers[1]
        let camera = Self.rest(chronology, on: 1)
        let from = chronology.pose(at: camera, focus: focus, lastOpened: nil, picked: nil)
        let to = chronology.pose(
            at: Self.rest(chronology, on: 4), focus: chronology.composers[4], lastOpened: nil, picked: nil)
        var travel = to - from
        travel.scale(by: 0.25)
        let pose = from + travel
        let point = CGPoint(x: pose.camera.x(1), y: pose.camera.y(1840))
        #expect(chronology.work(at: point, in: pose)?.id == focus.dated.first?.id)
        #expect(chronology.work(at: CGPoint(x: point.x, y: -100), in: pose) == nil)
    }

    @Test func widerYearColumnKeepsTheLaneAndRowsClear() {
        let chronology = Self.crowd(5)
        let camera = chronology.camera(
            on: chronology.composers[2], size: Self.size, rowHeight: Self.rowHeight, yearWidth: 80)
        #expect(camera.left >= 80 + Chronology.Chart.laneInset)
        #expect(camera.right < Chronology.Chart.rowsX(width: Self.size.width, yearWidth: 80))
    }

    // MARK: Ink

    private static func ink(
        plays: Bool = false, focus: CGFloat = 0, picked: CGFloat = 0, dim: CGFloat = 0, overview: CGFloat = 0
    ) -> ChronologyInk {
        ChronologyInk(plays: plays, weights: .init(focus: focus, picked: picked, dim: dim), overview: overview)
    }

    @Test func aScrubDrawsThePickedLineBoldWithItsDots() {
        let picked = Self.ink(picked: 1)
        #expect(picked.lineWidth == Layout.linePicked)
        #expect(picked.lineAccent == 1)
        #expect(picked.dotWidth == Layout.dotFocus)
        #expect(picked.dotRing == Layout.dotFocusRing)
        let quiet = Self.ink()
        #expect(quiet.lineWidth == Layout.line)
        #expect(quiet.lineAccent == 0)
        #expect(quiet.dotWidth == Layout.dot)
        #expect(quiet.dotRing == 0)
        // A picked line is never dim.
        #expect(Self.ink(picked: 1, dim: 1).lineOpacity(shaded: true) == 1)
        #expect(Self.ink(plays: true).lineWidth == Layout.linePlaying)
        #expect(Self.ink(plays: true, picked: 1).colour(1) == Palette.tint.color)
        #expect(Self.ink(focus: 1).lineWidth == Layout.lineMarked)
    }

    @Test func aReleasedLineGoesFromPickedToFocusWithoutADip() {
        for step in stride(from: 0, through: 1, by: 0.1) as StrideThrough<CGFloat> {
            let ink = Self.ink(focus: step, picked: 1 - step)
            #expect(ink.lineWidth >= Layout.lineMarked - 0.001)
            #expect(ink.lineWidth <= Layout.linePicked + 0.001)
            #expect(abs(ink.lineAccent - 1) < 0.001)
            #expect(abs(ink.dotWidth - Layout.dotFocus) < 0.001)
        }
    }

    @Test func theLifeIsDimUnderTheActivePartOfTheFocus() {
        #expect(Self.ink(focus: 1).lineOpacity(shaded: true) == Layout.lineDim)
        #expect(Self.ink(focus: 1).lineOpacity(shaded: false) == 1)
        #expect(Self.ink(focus: 1).activeOpacity == 1)
        #expect(Self.ink().lineOpacity(shaded: true) == 1)
        #expect(Self.ink().activeOpacity == 0)
        #expect(Self.ink(focus: 1, overview: 1).lineOpacity(shaded: true) == 1)
        #expect(Self.ink(dim: 1).lineOpacity(shaded: false) == Layout.lineDim)
    }

    @Test func theOverviewDrawsNoPlainDots() {
        #expect(Self.ink(overview: 1).dotOpacity == 0)
        #expect(Self.ink(picked: 1, overview: 1).dotOpacity == 0)
        #expect(Self.ink(dim: 1).dotOpacity == Layout.dotDim)
        // The composer last opened keeps small dots there.
        #expect(Self.ink(focus: 1, overview: 1).dotWidth == Layout.dot)
    }

    @Test func thePlayingComposerLiesOverThePickedOverTheFocusOverTheOthers() {
        #expect(Self.ink(plays: true).layer > Self.ink(picked: 1).layer)
        #expect(Self.ink(focus: 1, picked: 1).layer > Self.ink(focus: 1).layer)
        #expect(Self.ink(focus: 1).layer > Self.ink().layer)
    }

    @Test func aLineHoldsEachYearOnceAndKeepsItsFavouritesApart() throws {
        let chronology = ChronologyTests.chronology
        let playing = ChronologyTests.work("Nocturne, Op. 9 No. 2")
        let lines = chronology.lines(playing: playing) { $0.title == playing.title }
        #expect(lines.count == chronology.composers.count)
        #expect(lines.filter(\.plays).count == 1)
        let chopin = lines[6]
        #expect(chopin.plays)
        #expect(chopin.favourites == [1830])
        #expect(chopin.playingYear == 1830)
        #expect(chopin.dots == Array(Set(chopin.dots)).sorted())
        let years = ChronologyTests.composer("Frédéric Chopin").dated.compactMap(\.year)
        #expect(Set(chopin.dots + chopin.favourites) == Set(years))
    }
}
