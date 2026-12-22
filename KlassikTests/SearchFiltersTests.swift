import Foundation
import Testing

@testable import Klassik

/// The conditions of a search: term effects, counts and the narrowed results. Without a text the result rows are the
/// six tagged works, the people and the six albums; each recording lies in one work and one album.
struct SearchFiltersTests {
    typealias Term = Search.Term
    typealias Condition = Search.Condition

    static let dvorak = "Antonín Dvořák"
    static let chopin = "Frédéric Chopin"
    static let bach = "Johann Sebastian Bach"

    static func song(
        _ id: String, album: String, composer: String, work: String, genres: [String],
        people: [(role: String, sub: String?, name: String)]
    ) -> Song {
        Song(
            id: id, title: "Track 1", album: album, albumId: album, artist: nil, displayAlbumArtist: nil, track: 1,
            discNumber: 1, year: nil, genres: genres.map { Song.Genre(name: $0) }, displayComposer: composer,
            contributors: people.map {
                Song.Contributor(role: $0.role, subRole: $0.sub, artist: Song.Artist(id: $0.name, name: $0.name))
            },
            works: [Song.Work(name: work)])
    }

    static let kubelik: [(role: String, sub: String?, name: String)] = [
        ("conductor", nil, "Rafael Kubelík"), ("performer", nil, "Berliner Philharmoniker"),
    ]

    /// Seven recordings. Six carry Classical; the Bach partita carries no genre.
    static let songs: [Song] = [
        song(
            "d9", album: "Dvořák Symphonies", composer: dvorak, work: "Symphony No. 9",
            genres: ["Classical", "Symphony"], people: kubelik),
        song(
            "d8", album: "Dvořák Symphonies", composer: dvorak, work: "Symphony No. 8",
            genres: ["Classical", "Symphony"], people: kubelik),
        song(
            "t9", album: "New World", composer: dvorak, work: "Symphony No. 9", genres: ["Classical", "Symphony"],
            people: [("conductor", nil, "Václav Talich")]),
        song(
            "c1", album: "Nocturnes", composer: chopin, work: "Nocturne No. 1", genres: ["Classical", "Piano"],
            people: [("performer", "piano", "Pia Nissimo")]),
        song(
            "c2", album: "Ballades", composer: chopin, work: "Ballade No. 1", genres: ["Classical", "Piano"],
            people: [("performer", "piano", "Pia Nissimo")]),
        song(
            "b1", album: "Cello Suites", composer: bach, work: "Suite No. 1", genres: ["Classical", "Chamber"],
            people: [("performer", "cello", "Clara Cellotest")]),
        song(
            "b2", album: "Partitas", composer: bach, work: "Partita No. 2", genres: [],
            people: [("performer", "violin", "Viktor Strich")]),
    ]

    static let index = WorkIndex(songs: songs)
    static let search = Search(index: index)
    static let filters = SearchFilters(index: index)
    static let everything = filters.pool(of: nil)

    static func composer(_ name: String) -> Term { Term(scope: .composers, name: name) }
    static func conductor(_ name: String) -> Term { Term(scope: .conductors, name: name) }
    static func genre(_ name: String) -> Term { Term(scope: .genres, name: name) }

    @Test func composerlessAlbumKeepsItsSearchConditions() {
        let song = Self.song(
            "u", album: "Mystery", composer: "", work: "Lost Piece", genres: ["Chamber"], people: [])
        let index = WorkIndex(songs: [song])
        let filters = SearchFilters(index: index)
        let found = filters.narrow(nil, by: [Condition(terms: [Self.genre("Chamber")])]).results
        #expect(found.works.isEmpty)
        #expect(found.people.isEmpty)
        #expect(found.albums.map(\.title) == ["Mystery"])
    }

    static func summary(_ choices: [Search.Choice]) -> [String] {
        choices.map { choice in
            switch choice.effect {
            case .start: "\(choice.term.name) \(choice.count)"
            case .and: "\(choice.term.name) and \(choice.count)"
            case .or: "\(choice.term.name) or \(choice.count)"
            case .check: "\(choice.term.name) check \(choice.count)"
            }
        }
    }

    /// Classical is on every recording that carries a genre, so it filters nothing. The partita without a genre
    /// does not keep it.
    @Test func hidesAGenreThatEveryRecordingWithAGenreCarries() {
        let choices = Self.filters.choices(in: .genres, conditions: [], pool: Self.everything)
        #expect(Self.summary(choices) == ["Symphony 8", "Piano 6", "Chamber 4"])
    }

    @Test func termsOfAConditionJoinWithOrAndConditionsWithAnd() {
        let filters = Self.filters
        let all = Self.everything
        #expect(filters.count([], in: all) == 21)
        #expect(filters.count([Condition(terms: [Self.composer(Self.dvorak)])], in: all) == 8)
        let either = Condition(terms: [Self.composer(Self.dvorak), Self.composer(Self.chopin)])
        #expect(filters.count([either], in: all) == 14)
        #expect(filters.count([either, Condition(terms: [Self.genre("Piano")])], in: all) == 6)
        let kubelik = Condition(terms: [Self.conductor("Rafael Kubelík")])
        #expect(filters.count([Condition(terms: [Self.composer(Self.dvorak)]), kubelik], in: all) == 6)
        #expect(filters.count([kubelik, Condition(terms: [Self.genre("Piano")])], in: all) == 0)
    }

    /// Without an open condition a term adds a condition with "and". A term that leaves nothing does not show.
    @Test func aTermStartsAConditionWithAnd() {
        let conditions = [Condition(terms: [Self.composer(Self.dvorak)])]
        let conductors = Self.filters.choices(in: .conductors, conditions: conditions, pool: Self.everything)
        #expect(Self.summary(conductors) == ["Rafael Kubelík and 6", "Václav Talich and 4"])
    }

    /// A term in use shows a check, first in its list, wherever it is used. A second tap removes it.
    @Test func aTermInUseShowsACheckWhetherOrNotAConditionIsOpen() {
        let conditions = [Condition(terms: [Self.composer(Self.dvorak)])]
        let closed = Self.filters.choices(in: .composers, conditions: conditions, pool: Self.everything)
        #expect(Self.summary(closed) == ["Antonín Dvořák check 8"])
        let others = [Condition(terms: [Self.genre("Piano")]), Condition(terms: [Self.composer(Self.chopin)])]
        let open = Self.filters.choices(in: .genres, conditions: others, joining: 1, pool: Self.everything)
        #expect(Self.summary(open) == ["Piano check 6"])
    }

    /// With an open condition a term joins it with "or", and a term that it holds shows a check.
    @Test func aTermJoinsTheOpenConditionWithOr() {
        let conditions = [Condition(terms: [Self.composer(Self.dvorak)])]
        let composers = Self.filters.choices(
            in: .composers, conditions: conditions, joining: 0, pool: Self.everything)
        #expect(
            Self.summary(composers) == [
                "Antonín Dvořák check 8", "Johann Sebastian Bach or 15", "Frédéric Chopin or 14",
            ])
    }

    /// "Or" counts against the other conditions: only a piano recording can join the composer condition. The open
    /// condition shows its own term with a check even when nothing passes.
    @Test func orCountsPassTheOtherConditions() {
        let conditions = [
            Condition(terms: [Self.genre("Piano")]), Condition(terms: [Self.composer(Self.dvorak)]),
        ]
        #expect(Self.filters.count(conditions, in: Self.everything) == 0)
        let composers = Self.filters.choices(
            in: .composers, conditions: conditions, joining: 1, pool: Self.everything)
        #expect(Self.summary(composers) == ["Antonín Dvořák check 0", "Frédéric Chopin or 6"])
    }

    /// The counts use only the rows that the text found: the nocturne and the Nocturnes album.
    @Test func countsUseOnlyTheRowsThatTheTextFound() {
        let found = Self.search.results(for: "nocturne")
        #expect(found.rowCount == 2)
        let pool = Self.filters.pool(of: found)
        #expect(Self.filters.count([], in: pool) == 2)
        #expect(Self.summary(Self.filters.choices(in: .genres, conditions: [], pool: pool)) == ["Piano 2"])
        let composers = Self.filters.choices(in: .composers, conditions: [], pool: pool)
        #expect(Self.summary(composers) == ["Frédéric Chopin 2"])
    }

    @Test func orChoicesRequireTheirOwnMatchInTheTextPool() {
        let pool = Self.filters.pool(of: Self.search.results(for: "chopin"))
        let conditions = [Condition(terms: [Self.genre("Piano")])]
        let genres = Self.filters.choices(in: .genres, conditions: conditions, joining: 0, pool: pool)
        #expect(Self.summary(genres) == ["Piano check 3"])
        let composers = Self.filters.choices(in: .composers, conditions: conditions, joining: 0, pool: pool)
        #expect(Self.summary(composers) == ["Frédéric Chopin or 3"])
        let performers = Self.filters.choices(in: .performers, conditions: conditions, joining: 0, pool: pool)
        #expect(performers.map(\.term.name) == ["Pia Nissimo"])
    }

    @Test func orChoicesRequireTheirOwnMatchInOtherConditions() {
        let conditions = [
            Condition(terms: [Self.composer(Self.chopin)]), Condition(terms: [Self.genre("Piano")]),
        ]
        let genres = Self.filters.choices(in: .genres, conditions: conditions, joining: 1, pool: Self.everything)
        #expect(Self.summary(genres) == ["Piano check 6"])
    }

    /// A person in the results is one row, however many of their recordings pass.
    @Test func aPersonOfTheTextIsOneRow() {
        let pool = Self.filters.pool(of: Self.search.results(for: "kubelik"))
        #expect(Self.filters.count([], in: pool) == 1)
        let genres = Self.filters.choices(in: .genres, conditions: [], pool: pool)
        #expect(Self.summary(genres) == ["Symphony 1"])
    }

    @Test func theNarrowingFieldMatchesWordStarts() {
        let all = Self.everything
        let pia = Self.filters.choices(in: .performers, conditions: [], narrowing: "NISS", pool: all)
        #expect(pia.map(\.term.name) == ["Pia Nissimo"])
        #expect(Self.filters.choices(in: .performers, conditions: [], narrowing: "issimo", pool: all).isEmpty)
        let performers = Self.filters.choices(in: .performers, conditions: [], pool: all).map(\.term.name)
        #expect(Set(performers) == ["Berliner Philharmoniker", "Pia Nissimo", "Clara Cellotest", "Viktor Strich"])
    }

    /// The conditions narrow every section of the text's results. A work row counts its recordings that pass.
    @Test func conditionsNarrowTheResultsOfTheText() throws {
        let found = Self.search.results(for: "dvorak")
        #expect(found.works.count == 2)
        let filtered = Self.filters.narrow(found, by: [Condition(terms: [Self.conductor("Václav Talich")])])
        let work = try #require(filtered.results.works.first)
        #expect(filtered.results.works.map(\.title) == ["Symphony No. 9"])
        #expect(filtered.matching[work.id] == 1)
        #expect(work.recordings.count == 2)
        #expect(found.albums.map(\.title) == ["Dvořák Symphonies"])
        #expect(filtered.results.albums.isEmpty)
        let dvorak = try #require(filtered.results.people.first)
        #expect(filtered.results.people.map(\.name) == [Self.dvorak])
        #expect(dvorak.roles == [.init(label: "composer", count: 1, countsWorks: true)])
        #expect(dvorak.recordings == 1)
    }

    /// Without a text the conditions find tagged works, albums and the people of the recordings that pass.
    @Test func conditionsWithoutTextFindWorksPeopleAndAlbums() {
        let filtered = Self.filters.narrow(nil, by: [Condition(terms: [Self.genre("Piano")])])
        #expect(filtered.results.works.map(\.title) == ["Ballade No. 1", "Nocturne No. 1"])
        #expect(filtered.results.composers.map(\.name) == [Self.chopin])
        #expect(filtered.results.performers.map(\.name) == ["Pia Nissimo"])
        #expect(filtered.results.albums.map(\.title) == ["Ballades", "Nocturnes"])
    }

    /// Each person that the sheet lists as a term is a result of that term alone, with the counts of the person's
    /// recordings that pass.
    @Test func everyPersonTermFindsItsPersonWithoutText() throws {
        for scope in [Search.Scope.composers, .conductors, .performers] {
            for choice in Self.filters.choices(in: scope, conditions: [], pool: Self.everything) {
                let filtered = Self.filters.narrow(nil, by: [Condition(terms: [choice.term])])
                #expect(filtered.results.people.contains { $0.name == choice.term.name }, "\(choice.term.name)")
            }
        }
        let dvorak = try #require(
            Self.filters.narrow(nil, by: [Condition(terms: [Self.composer(Self.dvorak)])]).results.people.first {
                $0.name == Self.dvorak
            })
        #expect(dvorak.roles == [.init(label: "composer", count: 2, countsWorks: true)])
        #expect(dvorak.recordings == 3)
    }

    @Test func noConditionsLeaveTheResults() {
        let found = Self.search.results(for: "dvorak")
        let filtered = Self.filters.narrow(found, by: [])
        #expect(filtered.results.works.count == found.works.count)
        #expect(filtered.matching.isEmpty)
        #expect(Self.filters.narrow(nil, by: []).results.isEmpty)
    }

    /// The count under the title is the number of rows that the page shows: composers, works, albums, performers.
    @Test func theCountEqualsTheResultRows() {
        let found = Self.search.results(for: "dvorak")
        #expect(found.rowCount == found.works.count + found.people.count + found.albums.count)
        #expect(found.rowCount == 4)
        let filtered = Self.filters.narrow(found, by: [Condition(terms: [Self.conductor("Václav Talich")])])
        #expect(filtered.results.rowCount == 2)
        #expect(Self.filters.narrow(nil, by: []).results.rowCount == 0)
    }

    /// Without a text the count follows the works, people and albums that the conditions find.
    @Test func theCountOfConditionsWithoutTextCountsRowsNotRecordings() {
        let piano = [Condition(terms: [Self.genre("Piano")])]
        let filtered = Self.filters.narrow(nil, by: piano)
        #expect(Self.filters.count(piano, in: Self.everything) == 6)
        #expect(filtered.results.rowCount == 6)
    }

    /// A term counts the result rows that a tap on it leaves, not its recordings. Kubelík conducts two recordings;
    /// they leave both symphonies, Dvořák and the Dvořák Symphonies album.
    @Test func aTermCountsTheResultRowsThatItsTapLeaves() {
        let pool = Self.filters.pool(of: Self.search.results(for: "dvorak"))
        let conductors = Self.filters.choices(in: .conductors, conditions: [], pool: pool)
        #expect(Self.summary(conductors) == ["Rafael Kubelík 4", "Václav Talich 2"])
    }

    /// The three Dvořák recordings fold into one composer row, so the Symphony term counts one result.
    @Test func recordingsOfOneRowCountOnce() {
        let rows = Self.index.composers.map { $0.works.flatMap(\.recordings).map(\.id) }
        let pool = Self.filters.pool(rows: rows)
        #expect(Self.filters.count([], in: pool) == 3)
        let genres = Self.filters.choices(in: .genres, conditions: [], pool: pool)
        #expect(Self.summary(genres) == ["Chamber 1", "Piano 1", "Symphony 1"])
    }

    /// Every term shows the count that the sheet title shows after a tap on it, with or without a text, in "and" and
    /// in "or".
    @Test(arguments: [nil, "dvorak", "chopin", "symphony", "piano"] as [String?])
    func everyTermCountIsTheTitleCountAfterItsTap(text: String?) {
        let found = text.map { Self.search.results(for: $0) }
        let pool = Self.filters.pool(of: found)
        let starts: [[Condition]] = [
            [], [Condition(terms: [Self.genre("Piano")])], [Condition(terms: [Self.composer(Self.dvorak)])],
            [Condition(terms: [Self.genre("Symphony")]), Condition(terms: [Self.conductor("Rafael Kubelík")])],
        ]
        for conditions in starts {
            for joining in [nil] + Array(conditions.indices) {
                for scope in Search.Scope.allCases {
                    let choices = Self.filters.choices(
                        in: scope, conditions: conditions, joining: joining, pool: pool)
                    for choice in choices {
                        var after = conditions
                        switch choice.effect {
                        case .start, .and: after.append(Condition(terms: [choice.term]))
                        case .or: after[joining!].terms.append(choice.term)
                        case .check: break
                        }
                        let title = Self.filters.narrow(found, by: after).results.rowCount
                        #expect(choice.count == title, "\(choice.term.name) after \(conditions)")
                    }
                }
            }
        }
    }

    /// A scope that the library lacks lists no terms.
    @Test func anEmptyLibraryListsNoTerms() {
        let filters = SearchFilters(index: WorkIndex())
        for scope in Search.Scope.allCases {
            #expect(filters.choices(in: scope, conditions: [], pool: filters.pool(of: nil)).isEmpty)
        }
    }
}
