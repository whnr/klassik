import Foundation
import Testing

@testable import Klassik

struct ComposerWorksTests {
    static func song(
        _ id: String, work: String?, genres: [String], grouping: String? = nil, movement: (Int, Int)? = nil
    ) -> Song {
        var song = Song(
            id: id, title: "Track \(id)", album: "Album \(id)", albumId: "album-\(id)", track: 1, discNumber: 1,
            genres: genres.map { Song.Genre(name: $0) }, displayComposer: "Frédéric Chopin",
            works: work.map { [Song.Work(name: $0)] }, groupings: grouping.map { [$0] })
        if let movement {
            song.movements = [Song.Movement(name: "Movement \(movement.0)", number: movement.0, count: movement.1)]
        }
        return song
    }

    /// The titles of the one set that these works make.
    static func set(
        _ titles: [String], facts: [String: WorkFacts] = [:], filter: Set<String> = []
    ) throws -> [String] {
        let songs = titles.map { song($0, work: $0, genres: ["Concerto", $0], grouping: "The Set") }
        let composer = try #require(WorkIndex(songs: songs).composers.first)
        let rows = ComposerWorks(composer, facts: { facts[$0.title] }).rows(filter: filter)
        #expect(rows.count == 1)
        return try #require(rows.first).works.map(\.title)
    }

    static func facts(_ title: String, composed: YearSpan? = nil) -> WorkFacts {
        WorkFacts(id: title, title: title, composed: composed)
    }

    static func chopin(_ songs: [Song]) throws -> ComposerWorks {
        ComposerWorks(try #require(WorkIndex(songs: songs).composers.first), facts: { _ in nil })
    }

    @Test func rowsRunAToZAndFoldSets() throws {
        let works = try Self.chopin([
            Self.song("a", work: "Waltz in A minor", genres: ["Piano"]),
            Self.song("b", work: "Etude No. 2", genres: ["Piano"], grouping: "Etudes, Op. 10"),
            Self.song("c", work: "Etude No. 1", genres: ["Piano"], grouping: "Etudes, Op. 10"),
            Self.song("d", work: "Ballade No. 1", genres: ["Piano"]),
        ])
        let rows = works.rows()
        #expect(rows.map(\.title) == ["Ballade No. 1", "Etudes, Op. 10", "Waltz in A minor"])
        #expect(rows[1].works.map(\.title) == ["Etude No. 1", "Etude No. 2"])
    }

    /// The keys order these titles Spring, Autumn, Winter, Summer, and the RV numbers do the same.
    @Test func theFourSeasonsFollowTheirOpusNumbers() throws {
        let seasons = [
            "Violin Concerto in E major, Op. 8 No. 1, RV 269 \"Spring\"",
            "Violin Concerto in G minor, Op. 8 No. 2, RV 315 \"Summer\"",
            "Violin Concerto in F major, Op. 8 No. 3, RV 293 \"Autumn\"",
            "Violin Concerto in F minor, Op. 8 No. 4, RV 297 \"Winter\"",
        ]
        #expect(try Self.set(seasons) == seasons)
        #expect(try Self.set(seasons.reversed()) == seasons)
        // The dates of single concertos do not move them.
        let dated = [
            seasons[0]: Self.facts(seasons[0], composed: YearSpan(1725)),
            seasons[3]: Self.facts(seasons[3], composed: YearSpan(1718)),
        ]
        #expect(try Self.set(seasons, facts: dated) == seasons)
        // A genre chip leaves works out and keeps the order of the rest.
        #expect(try Self.set(seasons, filter: [seasons[2], seasons[1]]) == [seasons[1], seasons[2]])
    }

    @Test func aTagWithoutOpusTakesTheOpusOfMusicBrainz() throws {
        let facts = [
            "Spring": Self.facts("Concerto in E major, op. 8 no. 1, RV 269 “La primavera”", composed: YearSpan(1723)),
            "Summer": Self.facts("Concerto in G minor, op. 8 no. 2, RV 315 “L’estate”", composed: YearSpan(1723)),
            "Autumn": Self.facts("Concerto in F major, op. 8 no. 3, RV 293 “L’autunno”", composed: YearSpan(1723)),
            "Winter": Self.facts("Concerto in F minor, op. 8 no. 4, RV 297 “L’inverno”", composed: YearSpan(1723)),
        ]
        #expect(
            try Self.set(["Autumn", "Spring", "Summer", "Winter"], facts: facts)
                == ["Spring", "Summer", "Autumn", "Winter"])
    }

    @Test(arguments: [
        // The number in the opus counts as a number, and the key does not count.
        ["Étude in C major, Op. 10 No. 1", "Étude in A minor, Op. 10 No. 2", "Étude in A-flat major, Op. 10 No. 10"],
        ["Trio in G, Op. 1/2", "Trio in C, Op. 1 Nr. 3", "Sonata in A, Op. 2 No. 1", "Aria, Op. 10"],
        // A work without an opus follows those with one.
        ["Waltz, Op. 18", "Waltz, Op. 64 No. 1", "Polka"],
    ])
    func aSetFollowsOpusAndNumber(titles: [String]) throws {
        #expect(try Self.set(titles) == titles)
        #expect(try Self.set(titles.reversed()) == titles)
    }

    /// The tag names the opus and the RV number, and only MusicBrainz knows the number in the opus.
    @Test(arguments: ["op. 8 no. %", "op. 8: No. %"])
    func anOpusWithoutItsNumberTakesItFromMusicBrainz(opus: String) throws {
        let seasons = [
            "Violin Concerto in E major, Op. 8, RV 269", "Violin Concerto in G minor, Op. 8, RV 315",
            "Violin Concerto in F major, Op. 8, RV 293", "Violin Concerto in F minor, Op. 8, RV 297",
        ]
        let facts = Dictionary(
            uniqueKeysWithValues: seasons.enumerated().map { index, title in
                (title, Self.facts("Concerto, " + opus.replacingOccurrences(of: "%", with: "\(index + 1)")))
            })
        #expect(try Self.set(seasons, facts: facts) == seasons)
        #expect(try Self.set(seasons.reversed(), facts: facts) == seasons)
    }

    @Test func theOpusOfTheTagWinsOverAnotherOpus() throws {
        let titles = ["Sonata in C, Op. 2", "Sonata in A, Op. 3"]
        let facts = [titles[0]: Self.facts("Sonata, op. 20 no. 1"), titles[1]: Self.facts("Sonata, op. 1 no. 1")]
        #expect(try Self.set(titles, facts: facts) == titles)
    }

    /// The opus numbers of these series do not rise with the numbers of the works, and some works have none.
    @Test(arguments: [
        [
            "Symphony No. 1 in C minor", "Symphony No. 2 in B-flat major, Op. 4",
            "Symphony No. 3 in E-flat major, Op. 10", "Symphony No. 4 in D minor, Op. 13",
            "Symphony No. 5 in F major, Op. 76", "Symphony No. 6 in D major, Op. 60",
            "Symphony No. 7 in D minor, Op. 70", "Symphony No. 8 in G major, Op. 88",
            "Symphony No. 9 in E minor, Op. 95",
        ],
        [
            "Piano Sonata No. 13 in A major, Op. 120, D. 664", "Piano Sonata No. 14 in A minor, D. 784",
            "Piano Sonata No. 16 in A minor, Op. 42, D. 845", "Piano Sonata No. 17 in D major, Op. 53, D. 850",
            "Piano Sonata No. 21 in B-flat major, D. 960",
        ],
        [
            "Waltz No. 1 in E-flat major, Op. 18", "Waltz No. 6 in D-flat major, Op. 64 No. 1",
            "Waltz No. 9 in A-flat major, Op. 69 No. 1", "Waltz No. 14 in E minor, KK IVa/15",
        ],
        // One symphony under two titles does not end the series.
        [
            "Symphony No. 5 in F major, Op. 76", "Symphony No. 6 in D major, Op. 60",
            "Symphony No. 9 in E minor, Op. 95", "Symphony No. 9 in E minor, Op. 95 “From the New World”",
        ],
    ])
    func aNumberedSeriesKeepsItsNumbers(titles: [String]) throws {
        #expect(try Self.set(titles) == titles)
        #expect(try Self.set(titles.reversed()) == titles)
        #expect(try Self.set(titles, filter: [titles[2], titles[1]]) == [titles[1], titles[2]])
    }

    /// MusicBrainz can hold the opus that a short tag lacks.
    @Test func anOpusOfMusicBrainzDoesNotEndASeries() throws {
        let titles = ["Symphony No. 5", "Symphony No. 6"]
        let facts = [
            titles[0]: Self.facts("Symphony no. 5 in F major, op. 76"),
            titles[1]: Self.facts("Symphony no. 6 in D major, op. 60"),
        ]
        #expect(try Self.set(titles, facts: facts) == titles)
    }

    @Test func numbersThatStartAgainInEachOpusAreNoSeries() throws {
        let titles = ["Étude No. 1, Op. 10", "Étude No. 2, Op. 10", "Étude No. 1, Op. 25", "Étude No. 2, Op. 25"]
        #expect(try Self.set(titles) == titles)
        #expect(try Self.set(titles.reversed()) == titles)
    }

    /// One work without a number ends the series, also when a chip hides that work.
    @Test func aChipDoesNotMakeASeries() throws {
        let titles = ["Symphonic Variations, Op. 40", "Symphony No. 6, Op. 60", "Symphony No. 5, Op. 76"]
        #expect(try Self.set(titles) == titles)
        #expect(try Self.set(titles, filter: [titles[1], titles[2]]) == [titles[1], titles[2]])
    }

    @Test func aSetWithoutOpusFollowsTheDates() throws {
        let facts = [
            "Dawn": Self.facts("Dawn", composed: YearSpan(1905)),
            "Beach": Self.facts("Beach", composed: YearSpan(1899, 1903)),
            "Cloud": Self.facts("Cloud", composed: YearSpan(1899)),
        ]
        // A work without a date follows the dated ones.
        #expect(try Self.set(["Air", "Beach", "Cloud", "Dawn"], facts: facts) == ["Cloud", "Beach", "Dawn", "Air"])
    }

    /// The numbers name the place in a series, also when a later number is the older work.
    @Test func theNumberOfATitleComesBeforeItsDate() throws {
        let titles = ["Waltz No. 14 in E minor, KK IVa/15", "Waltz No. 15 in E major, KK IVa/12"]
        let facts = [
            titles[0]: Self.facts(titles[0], composed: YearSpan(1830)),
            titles[1]: Self.facts(titles[1], composed: YearSpan(1829)),
        ]
        #expect(try Self.set(titles, facts: facts) == titles)
    }

    @Test func aSetWithNeitherFollowsTheTitles() throws {
        let titles = ["Book 2", "Book 10", "Étude", "Evening", "Morning"]
        #expect(try Self.set(titles) == titles)
        #expect(try Self.set(titles.reversed()) == titles)
    }

    @Test func aSetOfOneWorkIsAWork() throws {
        let works = try Self.chopin([Self.song("a", work: "Etude No. 1", genres: [], grouping: "Etudes, Op. 10")])
        guard case .work = try #require(works.rows().first) else {
            Issue.record("expected a work row")
            return
        }
    }

    @Test func aGenreEveryWorkCarriesIsHidden() throws {
        let works = try Self.chopin([
            Self.song("a", work: "Ballade", genres: ["Classical", "Piano"]),
            Self.song("b", work: "Concerto", genres: ["Classical", "Orchestral"]),
            Self.song("c", work: "Etude", genres: ["Classical", "Piano"]),
        ])
        #expect(works.genres == ["Piano", "Orchestral"])
    }

    @Test func chipsJoinWithOr() throws {
        let works = try Self.chopin([
            Self.song("a", work: "Ballade", genres: ["Piano"]),
            Self.song("b", work: "Concerto", genres: ["Orchestral"]),
            Self.song("c", work: "Song", genres: ["Vocal"]),
        ])
        #expect(works.rows(filter: ["Piano", "Vocal"]).map(\.title) == ["Ballade", "Song"])
        #expect(works.rows(filter: ["Orchestral"]).map(\.title) == ["Concerto"])
        #expect(works.rows(filter: []).count == 3)
    }

    @Test func aSetKeepsOnlyTheWorksThatMatch() throws {
        let works = try Self.chopin([
            Self.song("a", work: "Nocturne 1", genres: ["Piano"], grouping: "Nocturnes"),
            Self.song("b", work: "Nocturne 2", genres: ["Arrangement"], grouping: "Nocturnes"),
            Self.song("c", work: "Nocturne 3", genres: ["Piano"], grouping: "Nocturnes"),
        ])
        #expect(works.rows(filter: ["Piano"]).first?.works.map(\.title) == ["Nocturne 1", "Nocturne 3"])
        #expect(works.rows(filter: ["Arrangement"]).first?.works.map(\.title) == ["Nocturne 2"])
    }

    /// A work shows under "Partial works" only when no recording holds it whole. Each album here is one
    /// recording.
    @Test func partialWorksFollowUnderTheirOwnHeading() throws {
        let works = try Self.chopin([
            Self.song("a", work: "Ballade", genres: ["Piano"]),
            Self.song("b", work: "Concerto", genres: ["Orchestral"], movement: (2, 3)),
            Self.song("c", work: "Concerto", genres: ["Orchestral"]),
            Self.song("d", work: "Sonata", genres: ["Piano"], movement: (3, 4)),
            Self.song("e", work: "Etude No. 1", genres: ["Piano"], grouping: "Etudes", movement: (1, 2)),
            Self.song("f", work: "Etude No. 2", genres: ["Piano"], grouping: "Etudes"),
        ])
        let parts = works.parts(separatingPartial: true)
        #expect(parts.map(\.title) == ["Works", "Partial works"])
        #expect(parts[0].rows.map(\.title) == ["Ballade", "Concerto", "Etudes"])
        #expect(parts[1].rows.map(\.title) == ["Sonata"])
        #expect(parts[0].rows.last?.works.count == 2)
        #expect(works.parts(filter: ["Orchestral"], separatingPartial: true).map(\.title) == ["Works"])
    }

    @Test func favouriteWorksLeadAndPartialFavouritesStayPartial() throws {
        let works = try Self.chopin([
            Self.song("a", work: "Ballade", genres: ["Piano"]),
            Self.song("b", work: "Concerto", genres: ["Piano"]),
            Self.song("c", work: "Waltz", genres: ["Piano"]),
            Self.song("d", work: "Etude", genres: ["Piano"]),
            Self.song("e", work: "Sonata", genres: ["Piano"], movement: (3, 4)),
            Self.song("f", work: "Fantasy", genres: ["Piano"], movement: (1, 4)),
        ])
        let id = { (title: String) in works.works.first { $0.title == title }!.id }
        let favourites: Set<String> = [id("Waltz"), id("Concerto"), id("Sonata")]
        let parts = works.parts(favourites: favourites, separatingPartial: true)
        #expect(parts.map(\.title) == ["Favourite works", "Works", "Partial works"])
        #expect(parts[0].rows.map(\.title) == ["Concerto", "Waltz"])
        #expect(parts[1].rows.map(\.title) == ["Ballade", "Etude"])
        #expect(parts[2].rows.map(\.title) == ["Fantasy", "Sonata"])
    }

    @Test func withTheSettingOffEveryFavouriteLeads() throws {
        let works = try Self.chopin([
            Self.song("a", work: "Ballade", genres: ["Piano"]),
            Self.song("b", work: "Sonata", genres: ["Piano"], movement: (3, 4)),
        ])
        let favourites = Set(works.works.filter { $0.title == "Sonata" }.map(\.id))
        let parts = works.parts(favourites: favourites, separatingPartial: false)
        #expect(parts.map(\.title) == ["Favourite works", "Works"])
        #expect(parts[0].rows.map(\.title) == ["Sonata"])
        #expect(parts[1].rows.map(\.title) == ["Ballade"])
    }

    @Test func noFavouritesAddNoSection() throws {
        let works = try Self.chopin([Self.song("a", work: "Ballade", genres: ["Piano"])])
        #expect(works.parts(favourites: [], separatingPartial: true).map(\.title) == ["Works"])
    }

    @Test func aFavouriteLeavesItsSetAndTheChipsStillApply() throws {
        let works = try Self.chopin([
            Self.song("a", work: "Etude No. 1", genres: ["Piano"], grouping: "Etudes"),
            Self.song("b", work: "Etude No. 2", genres: ["Piano"], grouping: "Etudes"),
            Self.song("c", work: "Song", genres: ["Vocal"]),
        ])
        let favourites = Set(works.works.map(\.id))
        let parts = works.parts(filter: ["Piano"], favourites: favourites, separatingPartial: true)
        #expect(parts.map(\.title) == ["Favourite works"])
        #expect(parts[0].rows.map(\.title) == ["Etude No. 1", "Etude No. 2"])
    }

    @Test func aSetStaysTogetherInWorks() throws {
        let works = try Self.chopin([
            Self.song("a", work: "Etude No. 1", genres: ["Piano"], grouping: "Etudes"),
            Self.song("b", work: "Etude No. 2", genres: ["Piano"], grouping: "Etudes"),
            Self.song("c", work: "Etude No. 3", genres: ["Piano"], grouping: "Etudes", movement: (1, 2)),
            Self.song("d", work: "Etude No. 4", genres: ["Piano"], grouping: "Etudes", movement: (1, 2)),
        ])
        for filter: Set<String> in [[], ["Piano"]] {
            let parts = works.parts(filter: filter, separatingPartial: true)
            #expect(parts.map(\.title) == ["Works"])
            #expect(parts[0].rows.count == 1)
            #expect(parts[0].rows.first?.works.count == 4)
        }
    }

    @Test func aSetOfPartialWorksStaysInWorks() throws {
        let works = try Self.chopin([
            Self.song("a", work: "Etude No. 1", genres: [], grouping: "Etudes", movement: (1, 2)),
            Self.song("b", work: "Etude No. 2", genres: [], grouping: "Etudes", movement: (1, 2)),
        ])
        let parts = works.parts(separatingPartial: true)
        #expect(parts.map(\.title) == ["Works"])
        #expect(parts[0].rows.first?.works.count == 2)
    }

    @Test func withTheSettingOffOneListHoldsEveryWork() throws {
        let works = try Self.chopin([
            Self.song("a", work: "Ballade", genres: ["Piano"]),
            Self.song("d", work: "Sonata", genres: ["Piano"], movement: (3, 4)),
        ])
        let parts = works.parts(separatingPartial: false)
        #expect(parts.map(\.title) == ["Works"])
        #expect(parts[0].rows.map(\.title) == ["Ballade", "Sonata"])
    }

    @Test func onlyPartialWorksShowOnlyThatHeading() throws {
        let works = try Self.chopin([Self.song("d", work: "Sonata", genres: ["Piano"], movement: (3, 4))])
        #expect(works.parts(separatingPartial: true).map(\.title) == ["Partial works"])
        // With nothing to show, the Works heading stays above the notice.
        let none = works.parts(filter: ["Vocal"], separatingPartial: true)
        #expect(none.map(\.title) == ["Works"])
        #expect(none[0].rows.isEmpty)
    }

    @Test func albumsWithoutWorkTagsStayAsOneEntry() throws {
        let works = try Self.chopin([
            Self.song("a", work: nil, genres: ["Piano"]),
            Self.song("b", work: "Ballade", genres: ["Piano"]),
        ])
        #expect(works.rows().count == 2)
    }
}

struct PortraitFramingTests {
    @Test func theFrameAlwaysCoversTheView() {
        let frame = CGSize(width: 390, height: 400)
        let faces = [
            nil, CGRect(x: 0.05, y: 0.05, width: 0.1, height: 0.1), CGRect(x: 0.8, y: 0.9, width: 0.2, height: 0.1),
        ]
        let images = [
            CGSize(width: 800, height: 1200), CGSize(width: 3000, height: 1000), CGSize(width: 390, height: 400),
        ]
        for face in faces {
            for image in images {
                let rect = PortraitFraming.rect(image: image, frame: frame, face: face)
                #expect(rect.minX <= 0.001 && rect.minY <= 0.001)
                #expect(rect.maxX >= frame.width - 0.001 && rect.maxY >= frame.height - 0.001)
            }
        }
    }

    @Test func aSmallFaceZoomsAtMostTwice() {
        let frame = CGSize(width: 400, height: 400)
        let image = CGSize(width: 2000, height: 2000)
        let fill = max(frame.width / image.width, frame.height / image.height)
        let face = CGRect(x: 0.45, y: 0.3, width: 0.02, height: 0.02)
        let rect = PortraitFraming.rect(image: image, frame: frame, face: face)
        #expect(rect.width <= image.width * fill * 2 + 0.001)
        #expect(rect.width > image.width * fill)
    }

    @Test func theFaceStaysInTheFrame() {
        let frame = CGSize(width: 390, height: 400)
        let face = CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.2)
        let rect = PortraitFraming.rect(image: CGSize(width: 1000, height: 1500), frame: frame, face: face)
        let centre = CGPoint(x: rect.minX + face.midX * rect.width, y: rect.minY + face.midY * rect.height)
        #expect(centre.x > 0 && centre.x < frame.width)
        #expect(centre.y > 0 && centre.y < frame.height * 0.6)
    }

    @Test func visibleAreaIsInsideThePicture() {
        let frame = CGSize(width: 390, height: 400)
        let rect = PortraitFraming.rect(image: CGSize(width: 1000, height: 1500), frame: frame, face: nil)
        let visible = PortraitFraming.visible(of: rect, in: frame)
        #expect(visible.minX >= -0.001 && visible.minY >= -0.001 && visible.maxX <= 1.001 && visible.maxY <= 1.001)
    }
}

struct PictureScrimTests {
    typealias RGB = PictureScrim.RGB

    private func grounds(_ picture: RGB, increased: Bool) -> (Double, Double) {
        let opacity = PictureScrim.opacity(over: picture, increasedContrast: increased)
        let ground = picture.covered(by: PictureScrim.hall, opacity: opacity)
        return (opacity, PictureScrim.contrast(over: ground))
    }

    @Test func aDarkPictureGetsTheMinimum() {
        #expect(PictureScrim.opacity(over: RGB(red: 0.1, green: 0.1, blue: 0.1), increasedContrast: false) == 0.25)
    }

    @Test(arguments: [0.4, 0.5, 0.6, 0.7, 0.8])
    func aLighterPictureGetsJustEnough(grey: Double) {
        let (opacity, ratio) = grounds(RGB(red: grey, green: grey, blue: grey), increased: false)
        #expect(opacity >= PictureScrim.minimum && opacity <= PictureScrim.maximum)
        #expect(ratio >= 4.5 - 0.01)
    }

    @Test func increaseContrastRaisesTheTargets() {
        let picture = RGB(red: 0.6, green: 0.6, blue: 0.6)
        let standard = PictureScrim.opacity(over: picture, increasedContrast: false)
        let increased = PictureScrim.opacity(over: picture, increasedContrast: true)
        #expect(increased > standard)
        #expect(PictureScrim.contrast(over: picture.covered(by: PictureScrim.hall, opacity: increased)) >= 7 - 0.01)
    }

    @Test func aWhitePictureStillReachesTheTarget() {
        let (opacity, ratio) = grounds(RGB(red: 1, green: 1, blue: 1), increased: true)
        #expect(opacity <= PictureScrim.maximum)
        #expect(ratio >= 7 - 0.01)
    }
}

/// Blur and scrim sit low and end beside the text (sz-rs30.1.105.72).
struct ScrimGeometryTests {
    let geometry = ScrimGeometry(
        frame: CGSize(width: 400, height: 460), textHeight: 100, textRight: 200, margin: Space.m.points)

    @Test func blurAndScrimStartCloseAboveTheName() {
        #expect(abs(geometry.blurTop * 460 - (100 + Layout.pictureBlurAbove)) < 0.001)
        #expect(abs(geometry.scrimTop * 460 - (100 + Layout.pictureScrimAbove)) < 0.001)
        #expect(geometry.blurTop == geometry.scrimTop)
        #expect(geometry.under < geometry.blurTop)
        // Both stay in the lower half of the picture for a name block of two lines.
        #expect(geometry.scrimTop < 0.5)
    }

    @Test func blurRampsAcrossTheFullStripAboveTheName() {
        for textHeight: CGFloat in [60, 100, 180] {
            var sized = geometry
            sized.textHeight = textHeight
            #expect(abs(sized.blurUnder * 460 - textHeight) < 0.001)
            #expect(abs((sized.blurTop - sized.blurUnder) * 460 - 72) < 0.001)
            #expect(sized.blurUnder < sized.under)
        }
    }

    @Test func blurAndScrimEndBesideTheLongestLine() {
        #expect(geometry.across == 0.5)
        #expect(abs(geometry.sideFull * 400 - (200 + Space.l.points)) < 0.001)
        #expect(abs(geometry.sideClear * 400 - (200 + Space.l.points + Layout.pictureSideFade)) < 0.001)
        #expect(geometry.sideClear < 1)
    }

    @Test func aLineAsWideAsThePictureKeepsTheFullWidth() {
        var wide = geometry
        wide.textRight = 390
        #expect(wide.sideFull == 1)
        #expect(wide.sideClear == 1)
        #expect(wide.across < 1)
    }
}

struct PortraitLoaderTests {
    private func request(_ url: String) -> (URL, Counter) { (URL(string: url)!, Counter()) }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func hit() { lock.withLock { value += 1 } }
    }

    @Test func aPictureOnAnUntrustedHostIsNeverRequested() async {
        for link in ["http://upload.wikimedia.org/a.jpg", "https://upload.example/a.jpg", "file:///etc/hosts"] {
            let (url, counter) = request(link)
            let loaded = await PortraitLoader.load(url) { _ in
                counter.hit()
                return .init(data: Data(), status: 200)
            }
            #expect(loaded == nil)
            #expect(counter.count == 0)
        }
    }

    @Test func anOversizeBodyGivesNoPicture() async {
        let (url, counter) = request("https://upload.wikimedia.org/a.jpg")
        let loaded = await PortraitLoader.load(url) { _ in
            counter.hit()
            return .init(data: Data(count: PortraitLoader.maxBytes + 1), status: 200)
        }
        #expect(loaded == nil)
        #expect(counter.count == 1)
    }

    @Test func aFailedOrNonImageBodyGivesNoPicture() async {
        let url = URL(string: "https://upload.wikimedia.org/a.jpg")!
        #expect(await PortraitLoader.load(url) { _ in .init(data: Data("not an image".utf8), status: 200) } == nil)
        #expect(await PortraitLoader.load(url) { _ in .init(data: Data(), status: 404) } == nil)
        #expect(await PortraitLoader.load(url) { _ in throw URLError(.timedOut) } == nil)
    }
}

/// The timeline translates content without changing its available width.
struct PageContentPositionTests {
    @Test func indicatorStaysBesideTheTimelineOnEitherSide() {
        for side in [TimelineSide.left, .right] {
            for timeline in [false, true] {
                let shift = Layout.contentShift(side: side, timeline: timeline)
                let inset = Layout.shiftedIndicatorInset(side: side, timeline: timeline)
                let beside = timeline && side == .right ? Measure.timeline : 0
                #expect(inset - shift == beside)
            }
        }
    }

    @Test func contentKeepsItsWidthOnEitherSide() {
        let centred = Layout.sideInsets(timelineOnLeft: nil)
        for side in [TimelineSide.left, .right] {
            let shift = Layout.contentShift(side: side, timeline: true)
            let shown = Layout.sideInsets(timelineOnLeft: side == .left)
            #expect(centred.left + shift == shown.left)
            #expect(centred.right - shift == shown.right)
            #expect(centred.left + centred.right == shown.left + shown.right)
            #expect(Layout.contentShift(side: side, timeline: false) == 0)
        }
    }
}
