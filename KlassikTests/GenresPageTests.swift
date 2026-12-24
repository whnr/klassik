import Foundation
import Testing

@testable import Klassik

/// The Genres page at its model: genre membership, unique-work counts and case variants, as values.html draws them.
struct GenresPageTests {
    static let chopin = "Frédéric Chopin"
    static let bach = "Johann Sebastian Bach"

    static func song(_ id: String, composer: String, work: String?, genres: [String]) -> Song {
        Song(
            id: id, title: "Track \(id)", album: "Album \(id)", albumId: "album-\(id)", track: 1, discNumber: 1,
            genres: genres.map { Song.Genre(name: $0) }, displayComposer: composer,
            contributors: [Song.Contributor(role: "composer", artist: Song.Artist(id: composer, name: composer))],
            works: work.map { [Song.Work(name: $0)] })
    }

    /// Two recordings of one nocturne, one tagged in lower case; two Bach albums without a work tag; one track
    /// without a genre.
    static let index = WorkIndex(songs: [
        song("n1", composer: chopin, work: "Nocturne No. 1", genres: ["Piano"]),
        song("n2", composer: chopin, work: "Nocturne No. 1", genres: ["piano"]),
        song("b1", composer: chopin, work: "Ballade No. 1", genres: ["Piano", "Romantic"]),
        song("u1", composer: bach, work: nil, genres: ["Baroque"]),
        song("u2", composer: bach, work: nil, genres: ["Baroque"]),
        song("s1", composer: bach, work: "Suite No. 1", genres: []),
    ])

    private func page(_ visit: ListPageVisit = .init(kind: .genres)) -> ListPage {
        ListPage(index: Self.index, listener: .init(), visit: visit, date: .now)
    }

    @Test func genresReadAToZWithTheirUniqueWorksAndNoLineForTracksWithoutAGenre() throws {
        let page = page()
        #expect(page.kind == .genres)
        #expect(page.title == L("Genres"))
        #expect(page.forms.isEmpty)
        #expect(page.sorts == [.az])
        let lines = try #require(page.sections.first?.lines)
        #expect(lines.map(\.name) == ["Baroque", "Piano", "Romantic"])
        // The nocturne counts once for both recordings; each Bach recording without a work tag counts as a work.
        #expect(lines.map(\.count) == [.works(2), .works(2), .works(1)])
        #expect(lines.map(\.destination) == [.genre("Baroque"), .genre("Piano"), .genre("Romantic")])
        #expect(page.count == 3)
        #expect(page.sentence == "3\u{00A0}Genres; sorted by name")
        #expect(page.empty == nil)
    }

    @Test func aValueLineShowsTheBareCountAndReadsItsUnit() throws {
        let line = try #require(page().sections.first?.lines.first)
        #expect(line.shownCount == 2.localized())
        #expect(line.spokenValue(in: .compact) == WorkIndex.Recording.count(2, .work))
    }

    @Test func caseVariantsMergeToTheMostCommonSpellingInTermsAndLines() {
        let filters = SearchFilters(index: Self.index)
        let genres = filters.choices(in: .genres, conditions: [], pool: filters.pool(of: nil)).map(\.term.name)
        #expect(genres.filter { $0.lowercased() == "piano" } == ["Piano"])
        let piano = Search.Condition(terms: [.init(scope: .genres, name: "Piano")])
        // Both recordings of the nocturne and the ballade carry the merged term.
        #expect(filters.recordings(matching: [piano]).count == 3)
    }

    @Test func conditionsNarrowEveryCountAndHideEmptyGenres() throws {
        let chopin = Search.Condition(terms: [.init(scope: .composers, name: Self.chopin)])
        let page = page(.init(kind: .genres, conditions: [chopin]))
        let lines = try #require(page.sections.first?.lines)
        #expect(lines.map(\.name) == ["Piano", "Romantic"])
        #expect(lines.map(\.count) == [.works(2), .works(1)])
        #expect(page.sentence == "2\u{00A0}Genres; sorted by name; filtered by Composer is \(Self.chopin)")
    }

    @Test func findMatchesNamesOnlyAndTheFilterSheetCountsGenreLines() throws {
        var visit = ListPageVisit(kind: .genres)
        visit.findText = "ro"
        let page = page(visit)
        #expect(page.sections.first?.lines.map(\.name) == ["Romantic"])
        #expect(page.findRows.count == 1)
        #expect(page.resultsCount == WorkIndex.Recording.count(1, .genreTitle))
        visit.findText = "zzzz"
        let none = self.page(visit)
        #expect(none.sections.isEmpty)
        #expect(none.empty == .matches)
    }

    @Test func aLibraryWithoutGenresSaysSo() {
        let index = WorkIndex(songs: [Self.song("s1", composer: Self.bach, work: "Suite No. 1", genres: [])])
        let page = ListPage(index: index, listener: .init(), visit: .init(kind: .genres), date: .now)
        #expect(page.empty == .library)
    }

    @Test func theGenresTileCountsTheGenreLinesAndOpensTheWholePage() throws {
        var row = LibraryRowSetup(kind: .links)
        row.links = ["genres"]
        let library = LibraryPage(index: Self.index, favourites: .init(), rows: [row], date: .now)
        let tile = try #require(library.sections.first?.links.first)
        #expect(tile.count == 3)
        #expect(tile.page == .genres)
    }
}
