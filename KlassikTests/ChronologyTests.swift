import CoreGraphics
import Foundation
import Testing

@testable import Klassik

/// The Chronology module on fixture songs and facts: overview, focus, rows, opening, the scrub
/// across the lines on screen, rows that stand for several works, and contemporaries.
@MainActor
struct ChronologyTests {
    /// Life dates and work period starts (P2031) as Wikidata gives them. Handel and Mendelssohn have no P2031.
    nonisolated static let facts: [String: PersonFacts] = [
        "Antonio Vivaldi": person("Antonio Vivaldi", 1678, 1741, active: 1703),
        "Johann Sebastian Bach": person("Johann Sebastian Bach", 1685, 1750, active: 1703),
        "George Frideric Handel": person("George Frideric Handel", 1685, 1759),
        "Wolfgang Amadeus Mozart": person("Wolfgang Amadeus Mozart", 1756, 1791, active: 1761),
        "Ludwig van Beethoven": person("Ludwig van Beethoven", 1770, 1827, active: 1782),
        "Felix Mendelssohn": person("Felix Mendelssohn", 1809, 1847),
        "Frédéric Chopin": person("Frédéric Chopin", 1810, 1849, active: 1817),
        "Johannes Brahms": person("Johannes Brahms", 1833, 1897, active: 1851),
        "Arvo Pärt": person("Arvo Pärt", 1935, nil, active: 1958),
        // Wikidata knows the person, but not when they were born.
        "Hildegard Fixture": person("Hildegard Fixture", nil, nil),
    ]

    /// Composition years, as MusicBrainz gives them. Every other work has no date.
    nonisolated static let years: [String: Int] = [
        "Le quattro stagioni": 1723,
        "Symphony No. 5": 1808,
        "Symphony No. 3": 1804,
        "Violin Concerto, Op. 64": 1844,
        "Étude, Op. 10 No. 1": 1829,
        "Étude, Op. 10 No. 2": 1830,
        "Étude, Op. 10 No. 3": 1832,
        "Nocturne, Op. 9 No. 2": 1830,
        "Ballade No. 1": 1835,
        "Ballade No. 4": 1842,
        "Fratres": 1977,
    ]

    nonisolated static let index = WorkIndex(
        songs: [
            ("Antonio Vivaldi", "Le quattro stagioni"),
            ("Johann Sebastian Bach", "Cello Suite No. 1"),
            ("George Frideric Handel", "Messiah"),
            ("Wolfgang Amadeus Mozart", "Requiem"),
            ("Ludwig van Beethoven", "Symphony No. 5"),
            ("Ludwig van Beethoven", "Symphony No. 3"),
            ("Felix Mendelssohn", "Violin Concerto, Op. 64"),
            ("Frédéric Chopin", "Étude, Op. 10 No. 1"),
            ("Frédéric Chopin", "Étude, Op. 10 No. 2"),
            ("Frédéric Chopin", "Étude, Op. 10 No. 3"),
            ("Frédéric Chopin", "Nocturne, Op. 9 No. 2"),
            ("Frédéric Chopin", "Ballade No. 1"),
            ("Frédéric Chopin", "Ballade No. 4"),
            ("Frédéric Chopin", "Mazurka, Op. 7 No. 1"),
            ("Frédéric Chopin", "Mazurka, Op. 7 No. 2"),
            ("Johannes Brahms", "Symphony No. 4"),
            ("Arvo Pärt", "Fratres"),
            ("Hildegard Fixture", "Ordo virtutum"),
            ("Anonymous Fixture", "Kyrie"),
        ].enumerated().map { EnrichmentTests.song(String($0.offset), composer: $0.element.0, work: $0.element.1) })

    nonisolated static func person(_ name: String, _ born: Int?, _ died: Int?, active: Int? = nil) -> PersonFacts {
        PersonFacts(qid: "Q\(abs(name.hashValue % 100_000))", name: name, born: born, died: died, activeFrom: active)
    }

    static let chronology = Chronology(
        index: index, facts: { facts[$0] }, year: { years[$0.title] }, now: 2026)

    static func composer(_ name: String) -> Chronology.Composer { chronology.composer(named: name)! }

    static func work(_ title: String) -> WorkIndex.Work {
        index.composers.flatMap(\.works).first { $0.title == title }!
    }

    // MARK: The overview

    @Test func overviewHoldsComposersWithLifeDatesInBirthOrder() {
        #expect(
            Self.chronology.composers.map(\.name) == [
                "Antonio Vivaldi", "George Frideric Handel", "Johann Sebastian Bach", "Wolfgang Amadeus Mozart",
                "Ludwig van Beethoven", "Felix Mendelssohn", "Frédéric Chopin", "Johannes Brahms", "Arvo Pärt",
            ])
        // Without a birth year, or without facts, a composer stays off the chart.
        #expect(Self.chronology.composer(named: "Hildegard Fixture") == nil)
        #expect(Self.chronology.composer(named: "Anonymous Fixture") == nil)
    }

    @Test func overviewYearsRunFromTheFirstBirthToTheLastLine() {
        // A living composer's line runs to the current year.
        #expect(Self.composer("Arvo Pärt").end(now: 2026) == 2026)
        #expect(Self.chronology.overviewYears == 1668...2031)
    }

    @Test func periodsAreBandsInOrder() {
        let periods = Chronology.periods
        #expect(periods.map(\.name) == ["Renaissance", "Baroque", "Classical", "Romantic", "Modern"])
        #expect(zip(periods, periods.dropFirst()).allSatisfy { $0.end == $1.start })
    }

    // MARK: One composer

    @Test func eachWorkHasItsOwnRowWhileTheRowsFit() {
        let chopin = Self.composer("Frédéric Chopin")
        let scale = Self.chronology.scale(of: chopin, height: 2000, rowHeight: 20)
        let rows = Self.chronology.rows(of: chopin, scale: scale)
        // Two works of one year are two rows: a row below its year is pushed, not merged.
        #expect(rows.map(\.years) == ["1829", "1830", "1830", "1832", "1835", "1842", "No date"])
        #expect(
            rows.map(\.title) == [
                "Étude, Op. 10 No. 1", "Étude, Op. 10 No. 2", "Nocturne, Op. 9 No. 2", "Étude, Op. 10 No. 3",
                "Ballade No. 1", "Ballade No. 4", "2 works",
            ])
        #expect(Set(rows.map(\.id)).count == rows.count)
        // A row sits at its year: the life fills the height above the undated row.
        #expect(rows[0].y == scale.y(1829))
        #expect(rows[2].y == rows[1].y + scale.rowHeight)
        #expect(scale.y(chopin.born) == 10)
        #expect(scale.y(1849) == scale.span)
    }

    @Test func rowsThatRunPastTheLifeMergeTheShortestSpanFirst() {
        let chopin = Self.composer("Frédéric Chopin")
        let scale = Self.chronology.scale(of: chopin, height: 150, rowHeight: 20)
        let rows = Self.chronology.rows(of: chopin, scale: scale)
        let dated = rows.filter { $0.from != nil }
        // The two works of 1830 merge first (no span), then 1829 with them (one year), then 1832 with 1835: the
        // same span of three years as 1829–32, but fewer works.
        #expect(dated.map(\.years) == ["1829–30", "1832–35", "1842"])
        #expect(dated.map(\.title) == ["3 works", "2 works", "Ballade No. 4"])
        #expect(dated.last!.y <= scale.span)
        // Rows never overlap.
        #expect(zip(rows, rows.dropFirst()).allSatisfy { $1.y - $0.y >= scale.rowHeight - 0.001 })
    }

    @Test func onlyTheStackThatRunsPastTheLifeMerges() {
        var chopin = Self.composer("Frédéric Chopin")
        for (index, year) in [1815, 1846, 1847, 1848, 1849, 1849].enumerated() { chopin.works[index].year = year }
        let scale = Self.chronology.scale(of: chopin, height: 150, rowHeight: 20)
        let rows = Self.chronology.rows(of: chopin, scale: scale)
        // The early work stands apart from the late stack and keeps its own row.
        #expect(rows.map(\.years) == ["1815", "1846–49", "No date"])
        #expect(rows[0].title == chopin.works[0].work.title)
        #expect(rows[1].title == "5 works")
    }

    @Test func spanAcrossTwoCenturiesKeepsBothYearsWhole() {
        let row = Chronology.Row(from: 1898, to: 1901, works: [], y: 0)
        #expect(row.years == "1898–1901")
    }

    @Test func posthumousSourceYearKeepsItsLabelAndReachableRow() throws {
        let work = Self.work("Ballade No. 4")
        let index = WorkIndex(songs: work.recordings.flatMap(\.songs))
        let chronology = Chronology(index: index, facts: { Self.facts[$0] }, year: { _ in 1870 }, now: 2026)
        let chopin = try #require(chronology.composer(named: "Frédéric Chopin"))
        let scale = chronology.scale(of: chopin, height: 600, rowHeight: 20)
        let row = try #require(chronology.rows(of: chopin, scale: scale).first)
        #expect(scale.years == 1810...1849)
        #expect(row.years == "1870")
        #expect(row.title == "Ballade No. 4")
        #expect(row.works.map(\.id) == [work.id])
        #expect(!row.opensList)
        #expect(row.y - scale.rowHeight / 2 >= 0)
        #expect(row.y + scale.rowHeight / 2 <= scale.height)
        #expect(chopin.dated.first?.year == 1870)
    }

    @Test func outOfLifeRowsFitWithoutOverlappingOtherRows() {
        var chopin = Self.composer("Frédéric Chopin")
        chopin.works[0].year = 1700
        chopin.works[5].year = 1900
        let scale = Self.chronology.scale(of: chopin, height: 200, rowHeight: 20)
        let rows = Self.chronology.rows(of: chopin, scale: scale)
        #expect(rows.allSatisfy { $0.y >= scale.rowHeight / 2 && $0.y <= scale.height - scale.rowHeight / 2 })
        #expect(zip(rows, rows.dropFirst()).allSatisfy { $1.y - $0.y >= scale.rowHeight - 0.001 })
        #expect(rows.flatMap(\.works).map(\.id).sorted() == chopin.works.map(\.id).sorted())
    }

    @Test func oneUndatedWorkHasACountAndOpensAList() throws {
        let brahms = Self.composer("Johannes Brahms")
        let scale = Self.chronology.scale(of: brahms, height: 600, rowHeight: 20)
        let row = try #require(Self.chronology.rows(of: brahms, scale: scale).last)
        #expect(row.years == "No date")
        #expect(row.title == "1 work")
        #expect(row.opensList)
        #expect(row.works.map(\.title) == ["Symphony No. 4"])
        #expect(row.y == scale.undatedY)
    }

    @Test func undatedWorksAreOneRowAtTheEnd() {
        let chopin = Self.composer("Frédéric Chopin")
        let scale = Self.chronology.scale(of: chopin, height: 600, rowHeight: 20)
        let undated = Self.chronology.rows(of: chopin, scale: scale).last
        #expect(undated?.from == nil)
        #expect(undated?.works.map(\.title) == ["Mazurka, Op. 7 No. 1", "Mazurka, Op. 7 No. 2"])
        #expect(undated?.y == scale.undatedY)
        // No undated work is placed on a guessed year: the midpoint of the life is gone.
        #expect(chopin.dated.allSatisfy { Self.years[$0.work.title] == $0.year })
    }

    @Test func lineIsDimBeforeTheWorkPeriodStartAndBrightFromIt() {
        let chronology = Self.chronology
        // The dim line runs on under the bright one, which comes later and so lies on top: their round ends
        // never meet with a gap at the work period start.
        #expect(
            chronology.segments(of: Self.composer("Frédéric Chopin")) == [
                .init(from: 1810, to: 1849, dim: true), .init(from: 1817, to: 1849, dim: false),
            ])
        // Without P2031 the line has no shading.
        #expect(
            chronology.segments(of: Self.composer("Felix Mendelssohn")) == [.init(from: 1809, to: 1847, dim: false)])
    }

    @Test func opensOnTheComposerOfWhatPlays() {
        let chronology = Self.chronology
        let left = Chronology.Position(level: .composer, composer: "Johannes Brahms")
        #expect(
            chronology.opening(playing: Self.work("Symphony No. 5"), left: left)
                == .init(level: .composer, composer: "Ludwig van Beethoven"))
        // Nothing plays: where the listener left it.
        #expect(chronology.opening(playing: nil, left: left) == left)
        let overview = Chronology.Position(level: .overview, composer: "Johannes Brahms")
        #expect(chronology.opening(playing: nil, left: overview) == overview)
        // A composer that plays but has no life dates cannot open the chart.
        #expect(chronology.opening(playing: Self.work("Kyrie"), left: left) == left)
        // First visit, or a composer that left the chart: the overview.
        #expect(chronology.opening(playing: nil, left: nil).level == .overview)
        #expect(
            chronology.opening(playing: nil, left: .init(level: .composer, composer: "Anonymous Fixture")).level
                == .overview)
    }

    @Test func placeOpensOnANewPlayingWorkAndElseWhereTheListenerLeftIt() throws {
        let suite = "chronology-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let place = ChronologyPlace(defaults: defaults)
        let fifth = Self.work("Symphony No. 5")
        #expect(place.open(Self.chronology, playing: fifth).composer == "Ludwig van Beethoven")
        // The listener moves on while the same work plays: the place stays there.
        place.keep(.init(level: .composer, composer: "Frédéric Chopin"))
        #expect(place.open(Self.chronology, playing: fifth).composer == "Frédéric Chopin")
        // A new work opens on its composer again.
        #expect(place.open(Self.chronology, playing: Self.work("Requiem")).composer == "Wolfgang Amadeus Mozart")
        // The last opened composer stays on the device, for the mark in the overview.
        place.keep(.init(level: .overview, composer: "Johannes Brahms"))
        let again = ChronologyPlace(defaults: defaults)
        #expect(again.lastOpened == "Johannes Brahms")
        #expect(again.open(Self.chronology, playing: nil) == .init(level: .overview, composer: "Johannes Brahms"))
        // The composer page opens on its composer, also while another composer plays.
        again.show(composer: "Felix Mendelssohn", playing: fifth)
        #expect(again.open(Self.chronology, playing: fifth).composer == "Felix Mendelssohn")
    }

    /// A second tap on the tab returns to the current composer: the one of what plays, also after the listener
    /// moved on, else the composer last shown, also from the overview.
    @Test func placeReturnsToTheCurrentComposer() throws {
        let suite = "chronology-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let place = ChronologyPlace(defaults: defaults)
        let fifth = Self.work("Symphony No. 5")
        let beethoven = Chronology.Position(level: .composer, composer: "Ludwig van Beethoven")
        #expect(place.open(Self.chronology, playing: fifth) == beethoven)
        place.keep(.init(level: .composer, composer: "Frédéric Chopin"))
        #expect(place.returnToCurrent(Self.chronology, playing: fifth) == beethoven)
        #expect(place.left == beethoven)
        place.keep(.init(level: .overview, composer: "Frédéric Chopin"))
        #expect(place.returnToCurrent(Self.chronology, playing: fifth) == beethoven)
        // Nothing plays, or its composer has no life dates: the composer last shown.
        let chopin = Chronology.Position(level: .composer, composer: "Frédéric Chopin")
        place.keep(.init(level: .overview, composer: "Frédéric Chopin"))
        #expect(place.returnToCurrent(Self.chronology, playing: nil) == chopin)
        place.keep(.init(level: .overview, composer: "Frédéric Chopin"))
        #expect(place.returnToCurrent(Self.chronology, playing: Self.work("Kyrie")) == chopin)
        // No composer shown yet, or one that left the chart: the overview.
        place.clear()
        #expect(place.returnToCurrent(Self.chronology, playing: nil).level == .overview)
        place.keep(.init(level: .composer, composer: "Anonymous Fixture"))
        #expect(place.returnToCurrent(Self.chronology, playing: nil).level == .overview)
    }

    @Test func playingComposerOpensWhenPendingPersonFactsArrive() throws {
        let suite = "chronology-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let place = ChronologyPlace(defaults: defaults)
        let fifth = Self.work("Symphony No. 5")
        let pending = Chronology(index: Self.index, facts: { _ in nil }, year: { Self.years[$0.title] })
        #expect(place.open(pending, playing: fifth).level == .overview)
        #expect(place.open(pending, playing: fifth).level == .overview)
        #expect(place.open(Self.chronology, playing: fifth) == .init(level: .composer, composer: fifth.composer))
        place.keep(.init(level: .composer, composer: "Frédéric Chopin"))
        #expect(place.open(Self.chronology, playing: fifth).composer == "Frédéric Chopin")
    }

    @Test func aCompilationPlaysTheWorkOfItsAudibleTrack() throws {
        func track(_ number: Int, _ composer: String, _ work: String) -> Song {
            WorkIndexTests.song("c\(number)", album: "Encores", track: number, composer: composer, work: work)
        }
        let index = WorkIndex(songs: [
            track(1, "Frédéric Chopin", "Nocturne, Op. 9 No. 2"),
            track(2, "Felix Mendelssohn", "Violin Concerto, Op. 64"),
            track(3, "Felix Mendelssohn", "Violin Concerto, Op. 64"),
        ])
        let album = try #require(index.album("Encores")).item
        // The whole album names only the composer of its first track.
        #expect(album.work.composer == "Frédéric Chopin")
        let concerto = index.work(playing: album, song: album.recording.songs[1])
        #expect(concerto?.composer == "Felix Mendelssohn")
        #expect(concerto?.title == "Violin Concerto, Op. 64")
        #expect(index.work(playing: album, song: album.recording.songs[0])?.composer == "Frédéric Chopin")
        let chronology = Chronology(index: index, facts: { Self.facts[$0] }, year: { Self.years[$0.title] })
        #expect(chronology.opening(playing: concerto, left: nil).composer == "Felix Mendelssohn")
        // A single work plays itself on every track.
        let work = try #require(concerto)
        let single = QueueItem(work: work, recording: work.recordings[0])
        #expect(index.work(playing: single, song: single.recording.songs[1])?.id == work.id)
        #expect(index.work(playing: nil, song: nil) == nil)
    }

    // MARK: The scrub

    @Test func scrubKeepsThePlayingTintAndDrawsThePickedDotsAsSelected() {
        let playing = ChronologyInk(composer: "Chopin", playing: "Chopin", picked: "Chopin", selected: "Bach")
        #expect(playing.line.colour == .tint)
        #expect(playing.line.width == Layout.linePicked)
        #expect(playing.dot.colour == .tint)
        #expect(playing.dot.width == Layout.dotFocus)
        let other = ChronologyInk(composer: "Brahms", playing: "Chopin", picked: "Brahms", selected: "Bach")
        #expect(other.line.colour == .textPrimary)
        #expect(other.line.width == Layout.linePicked)
        #expect(other.dot.colour == .textPrimary)
        #expect(other.dot.width == Layout.dotFocus)
        #expect(other.dot.ring == Layout.dotFocusRing)
        // Without a scrub a contemporary keeps its quiet line and small dots.
        let quiet = ChronologyInk(composer: "Brahms", playing: "Chopin", picked: nil, selected: "Bach")
        #expect(quiet.line.colour == .textTertiary)
        #expect(quiet.line.width == Layout.line)
        #expect(quiet.dot.colour == .textTertiary)
        #expect(quiet.dot.width == Layout.dot)
    }

    @Test func thePlayingComposerLiesOverTheSelectedOverTheOthers() {
        func layer(_ name: String, picked: String? = nil) -> Double {
            ChronologyInk(composer: name, playing: "Chopin", picked: picked, selected: "Bach").layer
        }
        #expect(layer("Chopin") > layer("Bach"))
        #expect(layer("Bach") > layer("Brahms"))
        // A scrub selects: the picked composer lies over the focus, but under the playing one.
        #expect(layer("Brahms", picked: "Brahms") > layer("Bach", picked: "Brahms"))
        #expect(layer("Chopin", picked: "Brahms") > layer("Brahms", picked: "Brahms"))
        #expect(layer("Chopin", picked: "Chopin") > layer("Bach", picked: "Chopin"))
    }

    @Test func aFavouriteDotTakesTheFavouriteAccentAtEverySize() {
        let cases = [
            ChronologyInk(composer: "Brahms", playing: "Chopin", picked: nil, selected: "Bach"),
            ChronologyInk(composer: "Bach", playing: "Chopin", picked: nil, selected: "Bach"),
            ChronologyInk(composer: "Brahms", playing: "Chopin", picked: "Brahms", selected: "Bach"),
            ChronologyInk(composer: "Chopin", playing: "Chopin", picked: nil, selected: "Bach"),
        ]
        for ink in cases {
            let favourite = ink.dot(favourite: true)
            #expect(favourite.colour == .favourite)
            #expect(favourite.width == ink.dot.width)
            #expect(favourite.ring == ink.dot.ring)
            #expect(ink.dot(favourite: false) == ink.dot)
        }
    }

    @Test func aFavouriteDotLiesWithThePlayingMarks() {
        let quiet = ChronologyInk(composer: "Brahms", playing: "Chopin", picked: nil, selected: "Bach")
        #expect(quiet.dotLayer(favourite: true) == ChronologyInk.top)
        #expect(quiet.dotLayer(favourite: false) == quiet.layer)
        let picked = ChronologyInk(composer: "Brahms", playing: "Chopin", picked: "Brahms", selected: "Bach")
        #expect(picked.dotLayer(favourite: true) > picked.layer)
    }

    @Test func favouriteDotsComeLastSoTheyLieOnTopOfTheirYear() {
        let chopin = Self.composer("Frédéric Chopin")
        let favourite = "Nocturne, Op. 9 No. 2"
        let dots = chopin.dots { $0.title == favourite }
        // Only dated works have dots; the favourite of 1830 follows the étude of its year and every other dot.
        #expect(dots.count == chopin.dated.count)
        #expect(dots.last?.work.title == favourite)
        #expect(dots.dropLast().map(\.id) == chopin.dated.filter { $0.work.title != favourite }.map(\.id))
        #expect(chopin.dots { _ in false }.map(\.id) == chopin.dated.map(\.id))
    }

    @Test func scrubMapsTheChartWidthOntoTheLinesInOrder() {
        #expect(Chronology.lane(at: 0, width: 300, count: 3) == 0)
        #expect(Chronology.lane(at: 99, width: 300, count: 3) == 0)
        #expect(Chronology.lane(at: 100, width: 300, count: 3) == 1)
        #expect(Chronology.lane(at: 299, width: 300, count: 3) == 2)
        // A finger past either edge stays on the outer line.
        #expect(Chronology.lane(at: -20, width: 300, count: 3) == 0)
        #expect(Chronology.lane(at: 340, width: 300, count: 3) == 2)
        #expect(Chronology.lane(at: 10, width: 300, count: 0) == nil)
    }

    @Test func lanesKeepTheOverviewOrderSoTheFocusNeverSwapsPlaces() {
        let lanes = Self.chronology.lanes(of: Self.composer("Johann Sebastian Bach"))
        #expect(lanes.map(\.name) == ["Antonio Vivaldi", "George Frideric Handel", "Johann Sebastian Bach"])
        let x = (0..<lanes.count).map { Chronology.Chart.laneX($0, count: lanes.count, width: 390) }
        #expect(x == x.sorted())
        #expect(x.last! < Chronology.Chart.rowsX(width: 390))
    }

    @Test func aRowOfSeveralWorksListsThem() {
        let chopin = Self.composer("Frédéric Chopin")
        let rows = Self.chronology.rows(
            of: chopin, scale: Self.chronology.scale(of: chopin, height: 150, rowHeight: 20))
        let row = rows.first { $0.years == "1829–30" }
        #expect(row?.works.map(\.title) == ["Étude, Op. 10 No. 1", "Étude, Op. 10 No. 2", "Nocturne, Op. 9 No. 2"])
        #expect(row?.opensList == true)
    }

    @Test func aComposerShowsAtMostTenLanesOnEachSide() throws {
        // Twenty-five composers whose lives all overlap, born a year apart.
        let names = (0..<25).map { "Crowd \(String(format: "%02d", $0))" }
        let facts = Dictionary(
            uniqueKeysWithValues: names.enumerated().map { ($1, Self.person($1, 1800 + $0, 1850 + $0)) })
        let index = WorkIndex(
            songs: names.enumerated().map { EnrichmentTests.song("crowd\($0)", composer: $1, work: "Sonata") })
        let chronology = Chronology(index: index, facts: { facts[$0] }, year: { _ in nil }, now: 2026)
        let middle = try #require(chronology.composer(named: names[12]))
        #expect(chronology.contemporaries(of: middle).count == 24)
        #expect(chronology.lanes(of: middle).map(\.name) == Array(names[2...22]))
        // A side with fewer lanes does not borrow from the other side.
        let early = try #require(chronology.composer(named: names[3]))
        #expect(chronology.lanes(of: early).map(\.name) == Array(names[0...13]))
    }

    // MARK: Contemporaries

    @Test func contemporariesOverlapTheActiveYearsWithTenYearsEachSide() {
        let chronology = Self.chronology
        // Mozart is active 1761–1791: the window is 1751–1801. Beethoven is active from 1782.
        #expect(chronology.composer(named: "Wolfgang Amadeus Mozart")?.window(now: 2026) == 1751...1801)
        #expect(
            chronology.contemporaries(of: Self.composer("Wolfgang Amadeus Mozart")).map(\.name) == [
                "George Frideric Handel", "Ludwig van Beethoven",
            ])
    }

    @Test func workDatesDoNotDecideWhoIsAContemporary() {
        // Handel and Bach hold no dated work, and still stand beside Vivaldi.
        let contemporaries = Self.chronology.contemporaries(of: Self.composer("Antonio Vivaldi")).map(\.name)
        #expect(contemporaries == ["George Frideric Handel", "Johann Sebastian Bach"])
        #expect(Self.composer("George Frideric Handel").dated.isEmpty)
    }

    @Test func withoutAWorkPeriodStartTheWindowIsTheWholeLifeWithNoBuffer() {
        let mendelssohn = Self.composer("Felix Mendelssohn")
        #expect(mendelssohn.window(now: 2026) == 1809...1847)
        // Brahms lived in those years, but is active from 1851: inside a buffer, outside the life.
        let names = Self.chronology.contemporaries(of: mendelssohn).map(\.name)
        #expect(names == ["Ludwig van Beethoven", "Frédéric Chopin"])
    }

    @Test func aContemporarysActiveYearsStartAtTheirWorkPeriodStart() {
        let brahms = Self.composer("Johannes Brahms")
        #expect(brahms.activeYears(now: 2026) == 1851...1897)
        // Chopin's window (1807–1859) holds Brahms's active years; Brahms's window (1841–1907) holds Chopin's.
        #expect(
            Self.chronology.contemporaries(of: Self.composer("Frédéric Chopin")).map(\.name).contains("Johannes Brahms")
        )
        #expect(Self.chronology.contemporaries(of: brahms).map(\.name) == ["Felix Mendelssohn", "Frédéric Chopin"])
    }
}
