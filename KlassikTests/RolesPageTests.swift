import Foundation
import Testing

@testable import Klassik

/// The Roles page and the role condition. Six recordings: a Requiem with conductor, soprano and arranger, a song cycle
/// with pianist, baritone and lyricist, two sonatas whose pianist is tagged "piano", a partita and a symphony whose
/// performers carry no subRole.
struct RolesPageTests {
    typealias Term = Search.Term
    typealias Condition = Search.Condition

    static let mozart = "Wolfgang Amadeus Mozart"
    static let schubert = "Franz Schubert"
    static let bach = "Johann Sebastian Bach"

    static func song(
        _ id: String, composer: String, work: String, genres: [String] = [],
        people: [(role: String, sub: String?, name: String)]
    ) -> Song {
        Song(
            id: id, title: "Track 1", album: "Album \(id)", albumId: id, artist: nil, displayAlbumArtist: nil,
            track: 1, discNumber: 1, year: nil, genres: genres.map { Song.Genre(name: $0) },
            displayComposer: composer,
            contributors: [Song.Contributor(role: "composer", artist: Song.Artist(id: composer, name: composer))]
                + people.map {
                    Song.Contributor(role: $0.role, subRole: $0.sub, artist: Song.Artist(id: $0.name, name: $0.name))
                },
            works: [Song.Work(name: work)])
    }

    static let songs: [Song] = [
        song(
            "requiem", composer: mozart, work: "Requiem", genres: ["Sacred"],
            people: [
                ("conductor", nil, "Karl Böhm"), ("performer", "soprano", "Edith Mathis"),
                ("arranger", nil, "Franz Xaver Süssmayr"),
            ]),
        song(
            "winterreise", composer: schubert, work: "Winterreise", genres: ["Lied"],
            people: [
                ("performer", "Piano", "Gerald Moore"), ("performer", "baritone", "Dietrich Fischer-Dieskau"),
                ("lyricist", nil, "Wilhelm Müller"),
            ]),
        song(
            "d960", composer: schubert, work: "Sonata D 960", genres: ["Piano"],
            people: [("performer", "piano", "Alfred Brendel")]),
        song(
            "d959", composer: schubert, work: "Sonata D 959", genres: ["Piano"],
            people: [("performer", "piano", "Alfred Brendel")]),
        song("partita", composer: bach, work: "Partita", people: [("performer", nil, "Hilary Hahn")]),
        song(
            "jupiter", composer: mozart, work: "Symphony No. 41",
            people: [("conductor", nil, "Karl Böhm"), ("performer", nil, "Wiener Philharmoniker")]),
    ]

    static let index = WorkIndex(songs: songs)
    static let filters = SearchFilters(index: index)

    static func role(_ name: String) -> Term { Term(scope: .roles, name: name) }
    static func composer(_ name: String) -> Term { Term(scope: .composers, name: name) }

    static func page(_ visit: ListPageVisit) -> ListPage {
        ListPage(index: index, listener: .init(), visit: visit, date: .now, searchFilters: filters)
    }

    static func lines(_ page: ListPage) -> [String] {
        page.sections.flatMap(\.lines).map { line in
            "\(line.isIndented ? "  " : "")\(line.name) \(line.count?.text ?? "")"
        }
    }

    static func names(_ page: ListPage) -> [String] { page.sections.flatMap(\.lines).map(\.name) }

    // MARK: Seam 1: the Roles page

    @Test func rolesReadAToZWithSubRolesUnderPerformersAndCountPeople() {
        let page = Self.page(.init(kind: .roles))
        #expect(page.title == L("Roles"))
        #expect(page.forms.isEmpty)
        #expect(page.sorts == [.az])
        #expect(
            Self.lines(page) == [
                "\(L("Arrangers")) 1", "\(L("Composers")) 3", "\(L("Conductors")) 1", "\(L("Lyricists")) 1",
                "\(L("Performers")) 9", "  baritone 1", "  piano 2", "  soprano 1",
            ])
        #expect(page.sections.allSatisfy { $0.title == nil && $0.form == .compact })
        #expect(page.count == 8)
        #expect(page.sentence == "8\u{00A0}Roles; sorted by name")
        #expect(page.resultsCount == "8\u{00A0}Roles")
    }

    @Test func aRoleLineShowsTheBareCountAndReadsPeople() throws {
        let piano = try #require(
            Self.page(.init(kind: .roles)).sections.flatMap(\.lines).first { $0.name == "piano" })
        #expect(piano.shownCount == 2.localized())
        #expect(piano.spokenValue(in: .compact) == L("\(2) people"))
    }

    @Test func aRoleCountsThePeopleOfThePageThatItOpens() throws {
        let lines = Self.page(.init(kind: .roles)).sections.flatMap(\.lines)
        for line in lines {
            let opened: ListPage
            switch try #require(line.destination.page) {
            case .composers(let start): opened = Self.page(.init(kind: .composers, start: start))
            case .performers(let start): opened = Self.page(.init(kind: .performers, start: start))
            case let page:
                Issue.record("\(line.name) opens \(page)")
                continue
            }
            #expect(line.count == .people(opened.count), "\(line.name)")
        }
    }

    @Test func caseVariantsMergeIntoTheSpellingOfMostTracks() {
        let lines = Self.page(.init(kind: .roles)).sections.flatMap(\.lines)
        #expect(lines.filter { $0.name.lowercased() == "piano" }.map(\.name) == ["piano"])
    }

    @Test func aLibraryWithoutSubRolesShowsPerformersWithoutIndentedLinesAndInventsNoGroups() {
        let plain = Self.songs.map { song in
            var song = song
            song.contributors = song.contributors?.map { contributor in
                var contributor = contributor
                contributor.subRole = nil
                return contributor
            }
            return song
        }
        let page = ListPage(index: WorkIndex(songs: plain), listener: .init(), visit: .init(kind: .roles), date: .now)
        #expect(
            Self.lines(page) == [
                "\(L("Arrangers")) 1", "\(L("Composers")) 3", "\(L("Conductors")) 1", "\(L("Lyricists")) 1",
                "\(L("Performers")) 9",
            ])
    }

    @Test func aRoleThatNobodyHoldsHides() {
        let page = ListPage(
            index: WorkIndex(songs: [Self.songs[2], Self.songs[4]]), listener: .init(), visit: .init(kind: .roles),
            date: .now)
        #expect(Self.lines(page) == ["\(L("Composers")) 2", "\(L("Performers")) 2", "  piano 1"])
    }

    @Test func findKeepsPerformersAsTheHeadOfAMatchingSubRoleAndCountsMatchesOnly() {
        let page = Self.page(.init(kind: .roles, findText: "pia"))
        #expect(Self.names(page) == [L("Performers"), "piano"])
        #expect(page.count == 1)
        #expect(page.sentence == "1\u{00A0}Role; sorted by name")
        let none = Self.page(.init(kind: .roles, findText: "zzzz"))
        #expect(none.empty == .matches)
    }

    @Test func conditionsNarrowEveryCountAndHideEmptyLines() {
        let schubert = [Condition(terms: [Self.composer(Self.schubert)])]
        let page = Self.page(.init(kind: .roles, conditions: schubert))
        #expect(
            Self.lines(page) == [
                "\(L("Composers")) 1", "\(L("Lyricists")) 1", "\(L("Performers")) 4", "  baritone 1", "  piano 2",
            ])
        // A tap carries the conditions on, behind the role.
        let piano = page.sections.flatMap(\.lines).first { $0.name == "piano" }
        let opens = ListPageStart(conditions: [Condition(terms: [Self.role("piano")])] + schubert)
        #expect(piano?.destination.page == .performers(opens))
    }

    @Test func anEmptyLibraryHasNoRolesYet() {
        let page = ListPage(index: WorkIndex(), listener: .init(), visit: .init(kind: .roles), date: .now)
        #expect(page.empty == .library)
    }

    // MARK: Seam 3: the role condition

    @Test func aRoleOnPerformersKeepsOnlyThePeopleWhoHoldIt() {
        let piano = Self.page(.init(kind: .performers, conditions: [Condition(terms: [Self.role("piano")])]))
        // Fischer-Dieskau sings on the recording that Moore plays, so a recording-wide match would keep him.
        #expect(Self.names(piano) == ["Alfred Brendel", "Gerald Moore"])
        #expect(piano.sentence == "2\u{00A0}Performers; sorted by name; filtered by Role is piano")
    }

    @Test func aMainRoleMatchesTheRoleItself() {
        let conductors = Self.page(.init(kind: .performers, conditions: [Condition(terms: [Self.role("conductor")])]))
        #expect(Self.names(conductors) == ["Karl Böhm"])
        #expect(conductors.sentence.hasSuffix("filtered by Role is \(L("Conductor"))"))
        let lyricists = Self.page(.init(kind: .performers, conditions: [Condition(terms: [Self.role("lyricist")])]))
        #expect(Self.names(lyricists) == ["Wilhelm Müller"])
    }

    @Test func roleConditionsCombineWithOrAndAnd() {
        let either = Condition(terms: [Self.role("piano"), Self.role("soprano")])
        #expect(Self.names(Self.page(.init(kind: .performers, conditions: [either]))).count == 3)
        let mozart = Condition(terms: [Self.composer(Self.mozart)])
        let both = Self.page(.init(kind: .performers, conditions: [either, mozart]))
        #expect(Self.names(both) == ["Edith Mathis"])
    }

    @Test func aRoleOnSearchKeepsRecordingsWhereThePerformerOccurs() throws {
        let piano = [Condition(terms: [Self.role("PIANO")])]
        let narrowed = Self.filters.narrow(nil, by: piano).results
        #expect(Set(narrowed.works.map(\.title)) == ["Winterreise", "Sonata D 960", "Sonata D 959"])
        // A composer passes on the recording; a performer only where they hold the role.
        #expect(Set(narrowed.people.map(\.name)) == [Self.schubert, "Gerald Moore", "Alfred Brendel"])
        let rows = narrowed.works.count + narrowed.people.count + narrowed.albums.count
        #expect(Self.filters.count(piano, in: Self.filters.pool(of: nil)) == rows)
    }

    /// Moore already keeps Winterreise through the piano. "Or baritone" still adds Fischer-Dieskau from that recording.
    @Test func aRoleJoinedWithOrAddsThePerformerOfARecordingThatAlreadyPasses() {
        let pool = Self.filters.pool(of: nil)
        let piano = [Condition(terms: [Self.role("piano")])]
        let choices = Self.filters.choices(in: .roles, conditions: piano, joining: 0, pool: pool)
        #expect(SearchFiltersTests.summary(choices) == ["piano check 9", "soprano or 13", "baritone or 10"])
        let either = [Condition(terms: [Self.role("piano"), Self.role("baritone")])]
        let tapped = Self.filters.narrow(nil, by: either).results
        #expect(tapped.rowCount == 10)
        #expect(tapped.people.contains { $0.name == "Dietrich Fischer-Dieskau" })
    }

    @Test func theRolesScopeListsSubRolesOnlyInTheirSpelling() {
        let choices = Self.filters.choices(in: .roles, conditions: [], pool: Self.filters.pool(of: nil))
        #expect(Set(choices.map(\.term.name)) == ["baritone", "piano", "soprano"])
        let piano = choices.first { $0.term.name == "piano" }
        let everything = Self.filters.pool(of: nil)
        #expect(piano?.count == Self.filters.count([Condition(terms: [Self.role("piano")])], in: everything))
        #expect(Search.Scope.allCases.last == .roles)
    }

    @Test func aPerformersPageCountsRoleChoicesAsItsOwnLines() {
        let page = Self.page(.init(kind: .performers))
        let pool = Self.filters.pool(rows: page.findRows, people: page.findPeople)
        let choices = Self.filters.choices(in: .roles, conditions: [], pool: pool)
        #expect(choices.first { $0.term.name == "piano" }?.count == 2)
        #expect(choices.first { $0.term.name == "baritone" }?.count == 1)
    }

    @Test func aLibraryWithoutSubRolesHasAnEmptyRolesScope() {
        let filters = SearchFilters(index: WorkIndex(songs: [Self.songs[4], Self.songs[5]]))
        #expect(filters.choices(in: .roles, conditions: [], pool: filters.pool(of: nil)).isEmpty)
    }

    @Test func aRoleTermKeepsItsKindInARecentSearch() {
        let term = RecentSearch.Term(Self.role("piano"))
        #expect(term.kind == .role)
        #expect(term.searchTerm == Self.role("piano"))
    }

    @Test func lyricistsAndArrangersArePerformersWithTheirRoles() throws {
        let muller = try #require(Self.index.performer(named: "Wilhelm Müller"))
        #expect(muller.entries.map(\.work.title) == ["Winterreise"])
        #expect(muller.roles.map(\.label) == ["lyricist"])
    }
}
