import Foundation
import Testing

@testable import Klassik

/// Favourites and Never heard test the result of Search, the line of a list page or the card of a Library row itself,
/// not one of its recordings.
@MainActor
struct ItemConditionTests {
    private typealias Term = Search.Term
    private typealias Condition = Search.Condition

    private static let bach = "Johann Sebastian Bach"
    private static let brahms = "Johannes Brahms"
    private static let chopin = "Frédéric Chopin"

    /// Bach is heard. The Chopin album holds a heard ballade and two works never heard. Brahms is never heard.
    private static let index = WorkIndex(songs: [
        song("suite", composer: bach, album: "Suites", conductor: "Pierre", heard: true),
        song("ballade", composer: chopin, album: "Chopin", conductor: "Maria", track: 1, heard: true),
        song("nocturne", composer: chopin, album: "Chopin", conductor: "Maria", track: 2),
        song("waltz", composer: chopin, album: "Chopin", conductor: "Maria", track: 3),
        song("symphony", composer: brahms, album: "Symphonies", conductor: "Claudio"),
    ])

    /// People in two roles. Brahms composes an unheard symphony and conducts a heard suite. Chopin composes an unheard
    /// waltz and arranges a heard partita. Viktor plays the violin on the symphony, which is unheard, and arranges the
    /// suite.
    private static let mixed = WorkIndex(songs: [
        song(
            "suite", composer: bach, album: "Suites", conductor: brahms, heard: true,
            people: [("arranger", nil, "Viktor")]),
        song(
            "partita", composer: bach, album: "Partitas", conductor: "Claudio", heard: true,
            people: [("arranger", nil, chopin)]),
        song("waltz", composer: chopin, album: "Chopin", conductor: "Claudio"),
        song(
            "symphony", composer: brahms, album: "Symphonies", conductor: "Maria",
            people: [("performer", "violin", "Viktor")]),
    ])

    private static func song(
        _ id: String, composer: String, album: String, conductor: String, track: Int = 1, heard: Bool = false,
        people: [(role: String, sub: String?, name: String)] = []
    ) -> Song {
        var song = LibraryPageTests.song(
            id, composer: composer, work: id, album: album, conductor: conductor, track: track,
            playCount: heard ? 1 : nil, played: heard ? "2026-10-05T08:00:00Z" : nil)
        let others = people.map {
            Song.Contributor(role: $0.role, subRole: $0.sub, artist: Song.Artist(id: $0.name, name: $0.name))
        }
        song.contributors = (song.contributors ?? []) + others
        return song
    }

    private static func composer(_ name: String) -> Term { Term(scope: .composers, name: name) }

    private static func row(_ kind: LibraryRowKind, _ conditions: [Condition]) -> LibraryRowSetup {
        var row = LibraryRowSetup(kind: kind)
        row.conditions = RecentSearch.terms(of: conditions)
        return row
    }

    private static func names(
        _ row: LibraryRowSetup, favourites: LibraryPage.Favourites = .init(),
        index: WorkIndex = ItemConditionTests.index
    ) -> Set<String> {
        let page = LibraryPageTests.page(rows: [row], favourites: favourites, index: index)
        let names = Set(page.sections.flatMap(\.cards).map(\.name))
        #expect(LibraryPage.matchingCount(row, index: index, favourites: favourites) == names.count)
        return names
    }

    private static var favourites: LibraryPage.Favourites {
        .init(
            composers: index.composers.filter { $0.name == chopin },
            performers: index.performers.filter { $0.name == "Pierre" },
            albums: index.albums.filter { $0.title == "Symphonies" },
            recordings: index.composers.flatMap(\.works).filter { $0.title == "nocturne" }
                .map { .init(work: $0, recording: $0.recordings[0]) })
    }

    // MARK: Library rows

    @Test func favouritesKeepsTheFavouriteItemsOfARow() {
        let favourite = [Condition(terms: [.favourites])]
        #expect(Self.names(Self.row(.composers, favourite), favourites: Self.favourites) == [Self.chopin])
        #expect(Self.names(Self.row(.performers, favourite), favourites: Self.favourites) == ["Pierre"])
        #expect(Self.names(Self.row(.albums, favourite), favourites: Self.favourites) == ["Symphonies"])
        #expect(Self.names(Self.row(.recordings, favourite), favourites: Self.favourites) == ["nocturne"])
        #expect(Self.names(Self.row(.composers, favourite)).isEmpty)
    }

    /// One heard work makes its composer, performer and album heard, also when most of the album is not.
    @Test func neverHeardKeepsTheItemsWithoutAHeardRecording() {
        let unheard = [Condition(terms: [.neverHeard])]
        #expect(Self.names(Self.row(.composers, unheard)) == [Self.brahms])
        #expect(Self.names(Self.row(.performers, unheard)) == ["Claudio"])
        #expect(Self.names(Self.row(.albums, unheard)) == ["Symphonies"])
        #expect(Self.names(Self.row(.recordings, unheard)) == ["nocturne", "waltz", "symphony"])
    }

    @Test func itemTermsJoinOtherTermsWithOrAndWithAnd() {
        let bach = Self.composer(Self.bach)
        let chopin = Self.composer(Self.chopin)
        func names(_ conditions: [Condition]) -> Set<String> {
            Self.names(Self.row(.composers, conditions), favourites: Self.favourites)
        }
        #expect(names([.init(terms: [.favourites, bach])]) == [Self.chopin, Self.bach])
        #expect(names([.init(terms: [.favourites, .neverHeard])]) == [Self.chopin, Self.brahms])
        #expect(names([.init(terms: [.favourites]), .init(terms: [.neverHeard])]).isEmpty)
        #expect(names([.init(terms: [.favourites]), .init(terms: [chopin])]) == [Self.chopin])
        #expect(names([.init(terms: [.favourites]), .init(terms: [bach])]).isEmpty)
    }

    /// The card of an uncredited part stands for the favourite recordings of that part.
    @Test func theAlbumOfAFavouriteUncreditedPartCountsAsFavourite() {
        let index = WorkIndex(songs: [
            Self.song("lost", composer: "", album: "Mystery", conductor: "Maria", heard: true)
        ])
        let favourites = LibraryPage.Favourites(uncredited: index.uncreditedParts { _ in true })
        let heard = Self.row(.heard, [.init(terms: [.favourites])])
        #expect(Self.names(heard, favourites: favourites, index: index) == ["Mystery"])
        #expect(Self.names(heard, index: index).isEmpty)
    }

    /// Each term counts the items that a tap on it leaves, next to a switch term and joined with one.
    @Test(arguments: [LibraryRowKind.composers, .performers, .albums, .recordings])
    func theSheetCountsFollowTheItemTerms(kind: LibraryRowKind) {
        let filters = SearchFilters(index: Self.index)
        let starts: [[Condition]] = [
            [.init(terms: [.favourites])], [.init(terms: [.neverHeard])], [.init(terms: [.favourites, .neverHeard])],
            [.init(terms: [.neverHeard]), .init(terms: [Self.composer(Self.brahms)])],
            [.init(terms: [.favourites, Self.composer(Self.bach)]), .init(terms: [Self.composer(Self.chopin)])],
        ]
        for conditions in starts {
            let row = Self.row(kind, conditions)
            let pool = LibraryPage.filterPool(
                row, index: Self.index, favourites: Self.favourites, filters: filters)
            for joining in [nil] + Array(conditions.indices) {
                for choice in filters.choices(in: .composers, conditions: conditions, joining: joining, pool: pool) {
                    var after = conditions
                    switch choice.effect {
                    case .start, .and: after.append(.init(terms: [choice.term]))
                    case .or: after[joining!].terms.append(choice.term)
                    case .check: break
                    }
                    let left = LibraryPage.matchingCount(
                        Self.row(kind, after), index: Self.index, favourites: Self.favourites, filters: filters)
                    #expect(choice.count == left, "\(choice.term.name) after \(conditions)")
                }
            }
        }
    }

    // MARK: Search

    private static let filters = SearchFilters(index: index)
    private static let mixedFilters = SearchFilters(index: mixed)

    private static func marks() throws -> Search.Favourites {
        let album = try #require(index.albums.first { $0.title == "Symphonies" })
        let work = try #require(index.composers.flatMap(\.works).first { $0.title == "nocturne" })
        let starred = try #require(album.tracks.first?.albumId)
        return .init(works: [work.id], people: [chopin, "Pierre"], albums: [starred])
    }

    @Test func searchKeepsTheFavouriteResultsOfEveryKind() throws {
        let marks = try Self.marks()
        let filtered = Self.filters.narrow(nil, by: [.init(terms: [.favourites])], favourites: marks)
        #expect(filtered.results.composers.map(\.name) == [Self.chopin])
        #expect(filtered.results.works.map(\.title) == ["nocturne"])
        #expect(filtered.results.albums.map(\.title) == ["Symphonies"])
        #expect(filtered.results.performers.map(\.name) == ["Pierre"])
        // The result passes as a whole, so its line counts its recordings and not those that match.
        #expect(filtered.matching.isEmpty)
        #expect(Self.filters.narrow(nil, by: [.init(terms: [.favourites])]).results.isEmpty)
    }

    private static let mixedMarks = Search.Favourites(people: [brahms, "Viktor"])

    /// Search, the list page and the Library row of a kind keep the same items for the same conditions.
    @Test func searchKeepsWhatTheListPagesAndTheLibraryRowsKeep() throws {
        let marks = try Self.marks()
        let bach = Self.composer(Self.bach)
        let arranger = Term(scope: .roles, name: "arranger")
        let cases: [[Condition]] = [
            [.init(terms: [.favourites])], [.init(terms: [.neverHeard])], [.init(terms: [.favourites, .neverHeard])],
            [.init(terms: [.favourites]), .init(terms: [.neverHeard])],
            [.init(terms: [.neverHeard]), .init(terms: [Self.composer(Self.chopin)])],
            [.init(terms: [.favourites, bach])], [.init(terms: [.neverHeard]), .init(terms: [bach])],
            [.init(terms: [.favourites]), .init(terms: [bach])], [.init(terms: [arranger])],
            [.init(terms: [.neverHeard, arranger])],
        ]
        for conditions in cases {
            checkParity(conditions, index: Self.index, filters: Self.filters, marks: marks)
            checkParity(conditions, index: Self.mixed, filters: Self.mixedFilters, marks: Self.mixedMarks)
        }
    }

    private func checkParity(
        _ conditions: [Condition], index: WorkIndex, filters: SearchFilters, marks: Search.Favourites
    ) {
        let results = filters.narrow(nil, by: conditions, favourites: marks).results
        let composers = Set(results.composers.map(\.name))
        let performers = Set(results.performers.map(\.name))
        let albums = Set(results.albums.map(\.title))

        let starred = index.albums.filter { $0.isFavourite(starred: marks.albums) }
        let listener = ListPage.Listener(
            people: Dictionary(
                uniqueKeysWithValues: marks.people.map { ($0, ListPage.Listener.Person(isFavourite: true)) }),
            albums: Set(starred.map(\.id)))
        let listed = names(page(.performers, conditions, listener: listener, index: index))
        #expect(composers == names(page(.composers, conditions, listener: listener, index: index)))
        // A person is one result of Search, and a composer row comes first.
        #expect(performers == listed.subtracting(composers), "\(conditions)")
        #expect(albums == names(page(.albums, conditions, listener: listener, index: index)))

        let favourites = LibraryPage.Favourites(
            composers: index.composers.filter { marks.people.contains($0.name) },
            performers: index.performers.filter { marks.people.contains($0.name) }, albums: starred)
        #expect(composers == Self.names(Self.row(.composers, conditions), favourites: favourites, index: index))
        #expect(listed == Self.names(Self.row(.performers, conditions), favourites: favourites, index: index))
        #expect(albums == Self.names(Self.row(.albums, conditions), favourites: favourites, index: index))
    }

    /// Viktor arranged a heard recording and plays on an unheard one. Performers counts both.
    @Test func aPerformerIsHeardThroughARecordingThatTheyArranged() {
        let unheard = Self.mixedFilters.narrow(nil, by: [.init(terms: [.neverHeard])]).results
        #expect(unheard.performers.map(\.name) == ["Maria"])
    }

    /// The composer state of Brahms must not carry his heard Bach recording into the results.
    @Test func aComposerWhoConductsPassesAsTheItemThatShows() {
        let bach = Condition(terms: [Self.composer(Self.bach)])
        let unheard = Self.mixedFilters.narrow(nil, by: [.init(terms: [.neverHeard]), bach]).results
        #expect(unheard.people.isEmpty)
        let all = Self.mixedFilters.narrow(nil, by: [bach]).results
        #expect(all.composers.map(\.name) == [Self.bach])
        #expect(Set(all.performers.map(\.name)) == [Self.brahms, Self.chopin, "Claudio", "Viktor"])
    }

    /// A text narrows the results first, and a work that does not pass by its own state counts the recordings that do.
    @Test func searchJoinsItemTermsWithTextAndOtherTerms() throws {
        let marks = try Self.marks()
        let found = Search(index: Self.index).results(for: "chopin")
        let unheard = Self.filters.narrow(found, by: [.init(terms: [.neverHeard])], favourites: marks)
        #expect(Set(unheard.results.works.map(\.title)) == ["nocturne", "waltz"])
        #expect(unheard.results.composers.isEmpty)
        let either = Self.filters.narrow(
            nil, by: [.init(terms: [.favourites, Self.composer(Self.bach)])], favourites: marks)
        #expect(Set(either.results.works.map(\.title)) == ["nocturne", "suite"])
        #expect(Array(either.matching.values) == [1])
    }

    /// Recordings that a composer only performs on do not make the composer heard, as on Composers.
    @Test func aComposerWhoPerformsIsHeardThroughTheirWorks() {
        let index = WorkIndex(songs: [
            Self.song("suite", composer: Self.bach, album: "Suites", conductor: Self.brahms, heard: true),
            Self.song("symphony", composer: Self.brahms, album: "Symphonies", conductor: "Claudio"),
        ])
        let unheard = SearchFilters(index: index).narrow(nil, by: [.init(terms: [.neverHeard])])
        #expect(unheard.results.composers.map(\.name) == [Self.brahms])
    }

    /// The count of each term is the number of results after a tap on it.
    @Test func theSheetOfSearchCountsItsResults() throws {
        let starts: [[Condition]] = [
            [.init(terms: [.favourites])], [.init(terms: [.neverHeard])],
            [.init(terms: [.favourites, Self.composer(Self.bach)]), .init(terms: [.neverHeard])],
        ]
        let marks = try Self.marks()
        checkCounts(starts, index: Self.index, filters: Self.filters, marks: marks, text: "chopin")
    }

    /// A composer who also performs is one result, whichever of the two passes.
    @Test func theSheetOfSearchCountsAPersonInTwoRolesOnce() {
        let bach = Self.composer(Self.bach)
        let starts: [[Condition]] = [
            [], [.init(terms: [bach])], [.init(terms: [.favourites])], [.init(terms: [.neverHeard])],
            [.init(terms: [.favourites, bach])], [.init(terms: [.neverHeard]), .init(terms: [bach])],
            [.init(terms: [.neverHeard, bach]), .init(terms: [.favourites])],
        ]
        checkCounts(starts, index: Self.mixed, filters: Self.mixedFilters, marks: Self.mixedMarks, text: "brahms")
    }

    private func checkCounts(
        _ starts: [[Condition]], index: WorkIndex, filters: SearchFilters, marks: Search.Favourites, text: String
    ) {
        for found in [nil, Search(index: index).results(for: text)] {
            for conditions in starts {
                let pool = filters.pool(of: found, conditions: conditions, favourites: marks)
                if !conditions.isEmpty {
                    let shown = filters.narrow(found, by: conditions, favourites: marks).results.rowCount
                    #expect(filters.count(conditions, in: pool) == shown)
                }
                for joining in [nil] + Array(conditions.indices) {
                    let choices = Search.Scope.allCases.flatMap {
                        filters.choices(in: $0, conditions: conditions, joining: joining, pool: pool)
                    }
                    for choice in choices {
                        var after = conditions
                        switch choice.effect {
                        case .start, .and: after.append(.init(terms: [choice.term]))
                        case .or: after[joining!].terms.append(choice.term)
                        case .check: break
                        }
                        let left = filters.narrow(found, by: after, favourites: marks).results.rowCount
                        #expect(choice.count == left, "\(choice.term.name) after \(conditions)")
                    }
                }
            }
        }
    }

    @Test func theSwitchesAreTheSameEverywhereUnlessOneFiltersNothing() {
        #expect([Term].switches() == [.onThisIPhone, .favourites, .neverHeard])
        #expect([Term].switches(without: [.favourites]) == [.onThisIPhone, .neverHeard])
    }

    @Test func aRowOffersNoSwitchThatEveryItemMeetsOrNone() {
        #expect(LibraryRowSetup(kind: .composers).filterSwitches == [.onThisIPhone, .favourites, .neverHeard])
        #expect(LibraryRowSetup(kind: .favourites).filterSwitches == [.onThisIPhone, .neverHeard])
        #expect(LibraryRowSetup(kind: .heard).filterSwitches == [.onThisIPhone, .favourites])
        // A row sorted by last heard holds heard items only.
        var sorted = LibraryRowSetup(kind: .composers)
        sorted.sort = .heard
        #expect(sorted.filterSwitches == [.onThisIPhone, .favourites])
    }

    // MARK: List pages

    private func page(
        _ kind: ListPageKind, _ conditions: [Condition], listener: ListPage.Listener = .init(),
        index: WorkIndex = ItemConditionTests.index
    ) -> ListPage {
        ListPage(
            index: index, listener: listener,
            visit: ListPageVisit(kind: kind, conditions: conditions, sort: .az), date: .now)
    }

    private func names(_ page: ListPage) -> Set<String> { Set(page.sections.flatMap(\.lines).map(\.name)) }

    @Test func aListPageTestsTheLineItself() throws {
        let album = try #require(Self.index.albums.first { $0.title == "Symphonies" })
        let person = [Self.chopin: ListPage.Listener.Person(isFavourite: true), "Pierre": .init(isFavourite: true)]
        let favourite = [Condition(terms: [.favourites])]
        #expect(names(page(.composers, favourite, listener: .init(people: person))) == [Self.chopin])
        #expect(names(page(.performers, favourite, listener: .init(people: person))) == ["Pierre"])
        #expect(names(page(.albums, favourite, listener: .init(albums: [album.id]))) == ["Symphonies"])
        let starred = ListPage.Listener(isFavouriteRecording: { $0.songs.first?.id == "waltz" })
        #expect(names(page(.recordings, favourite, listener: starred)) == ["waltz"])

        let unheard = [Condition(terms: [.neverHeard])]
        #expect(names(page(.composers, unheard)) == [Self.brahms])
        #expect(names(page(.performers, unheard)) == ["Claudio"])
        #expect(names(page(.albums, unheard)) == ["Symphonies"])
        #expect(names(page(.recordings, unheard)) == ["nocturne", "waltz", "symphony"])
    }

    @Test func theFavouritesPageTestsWhetherEachFavouriteIsHeard() {
        let people = [Self.chopin, Self.brahms].map { ($0, ListPage.Listener.Person(isFavourite: true)) }
        let listener = ListPage.Listener(people: Dictionary(uniqueKeysWithValues: people))
        let unheard = page(.favourites, [.init(terms: [.neverHeard])], listener: listener)
        #expect(names(unheard) == [Self.brahms])
        #expect(unheard.count == 1)
    }

    @Test func thePickerOfAListPageCountsItsLines() {
        let filters = SearchFilters(index: Self.index)
        let conditions = [Condition(terms: [.neverHeard])]
        let shown = page(.recordings, conditions)
        let pool = filters.pool(rows: shown.findRows, people: shown.findPeople, states: shown.findStates)
        let choices = filters.choices(in: .composers, conditions: conditions, pool: pool)
        #expect(choices.map(\.term.name) == [Self.chopin, Self.brahms])
        #expect(choices.map(\.count) == [2, 1])
    }

    @Test func theSentenceNamesTheSwitchTerms() {
        #expect(
            page(.composers, [.init(terms: [.neverHeard])]).sentence
                == "1\u{00A0}Composer; sorted by name; filtered by never heard")
        let either = page(.composers, [.init(terms: [.favourites, Self.composer(Self.bach)])])
        #expect(either.sentence.hasSuffix("filtered by favourites or Composer is Johann Sebastian Bach"))
    }

    @Test func aPageOffersTheSwitchesThatItsLinesCanMeet() {
        for kind in [ListPageKind.composers, .performers, .albums, .recordings] {
            #expect(kind.traits.filterSwitches == [.onThisIPhone, .favourites, .neverHeard])
        }
        #expect(ListPageKind.favourites.traits.filterSwitches == [.onThisIPhone, .neverHeard])
        // A genre or a role has no favourite or heard state.
        #expect(ListPageKind.genres.traits.filterSwitches == [.onThisIPhone])
        #expect(ListPageKind.roles.traits.filterSwitches == [.onThisIPhone])
    }

    @Test func theFilterSettingNamesItsOnlyTermAndCountsMore() {
        #expect([Condition]().settingValue == "None")
        #expect([Condition(terms: [.neverHeard])].settingValue == "Never heard")
        let bach = Term(scope: .composers, name: Self.bach)
        #expect([Condition(terms: [bach])].settingValue == Self.bach)
        #expect([Condition(terms: [bach, .neverHeard])].settingValue == "2 terms")
        #expect([Condition(terms: [bach]), Condition(terms: [.neverHeard])].settingValue == "2 terms")
    }

    @Test func aRowTitleHandsItsSwitchTermsToThePage() throws {
        let row = Self.row(.composers, [.init(terms: [.neverHeard])])
        let section = try #require(LibraryPageTests.page(rows: [row], index: Self.index).sections.first)
        guard case .composers(let start) = section.titlePage else {
            Issue.record("The Composers row must open Composers")
            return
        }
        #expect(start.conditions == [.init(terms: [.neverHeard])])
    }
}
