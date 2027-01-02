import Foundation
import SwiftUI
import Testing

@testable import Klassik

struct ListPageTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private var index: WorkIndex {
        WorkIndex(songs: [
            song("b", composer: "Ludwig van Beethoven", work: "Symphony"),
            song("c", composer: "Frédéric Chopin", work: "Ballade"),
            song("a", composer: "Johann Sebastian Bach", work: "Suite"),
            song("d", composer: "Frédéric Chopin", work: "Nocturne"),
        ])
    }

    @Test func composersReturnFactsCountsAndFlatNameOrder() throws {
        let listener = ListPage.Listener(
            people: ["Frédéric Chopin": .init(years: "1810–1849", isFavourite: true)])
        let page = ListPage(index: index, listener: listener, visit: .init(kind: .composers), date: date)
        #expect(page.title == L("Composers"))
        #expect(page.forms == [.rich, .compact, .grid])
        #expect(page.sections.count == 1)
        #expect(page.sections.first?.title == nil)
        let lines = try #require(page.sections.first?.lines)
        #expect(lines.map(\.name) == ["Johann Sebastian Bach", "Ludwig van Beethoven", "Frédéric Chopin"])
        #expect(lines.map(\.count) == [.works(1), .works(1), .works(2)])
        #expect(lines[2].facts == ["1810–1849"])
        #expect(lines[2].isFavourite)
        #expect(lines[0].facts.isEmpty)
        #expect(lines[2].destination == .composer("Frédéric Chopin"))
        #expect(page.count == 3)
        #expect(page.sentence == "3\u{00A0}Composers; sorted by name")
    }

    @Test func findAndConditionsNarrowCountsAndShowAllKeepsTheFindText() {
        var visit = ListPageVisit(
            kind: .composers, conditions: [.init(terms: [.init(scope: .composers, name: "Frédéric Chopin")])])
        visit.findText = "bach"
        let empty = ListPage(index: index, listener: .init(), visit: visit, date: date)
        #expect(empty.count == 0)
        #expect(empty.sections.isEmpty)
        visit.showAll()
        #expect(visit.findText == "bach")
        #expect(visit.conditions.isEmpty)
        let found = ListPage(index: index, listener: .init(), visit: visit, date: date)
        #expect(found.count == 1)
        #expect(found.sections.first?.lines.first?.name == "Johann Sebastian Bach")
        #expect(found.sentence == "1\u{00A0}Composer; sorted by name")
        visit.findText = "FRED cho"
        #expect(ListPage(index: index, listener: .init(), visit: visit, date: date).count == 1)
    }

    @Test func todayKeepsTheGivenOrderAndFindNarrowsBothSections() {
        var visit = ListPageVisit(kind: .composers)
        visit.today = ["Frédéric Chopin", "Johann Sebastian Bach", "Frédéric Chopin", "Gone"]
        let page = ListPage(index: index, listener: .init(), visit: visit, date: date)
        #expect(page.sections.map(\.title) == ["Today", "All others"])
        #expect(
            page.sections.map { $0.lines.map(\.name) } == [
                ["Frédéric Chopin", "Johann Sebastian Bach"], ["Ludwig van Beethoven"],
            ])
        #expect(page.count == 3)
        visit.findText = "bach"
        let narrowed = ListPage(index: index, listener: .init(), visit: visit, date: date)
        #expect(narrowed.sections.count == 1)
        #expect(narrowed.sections.first?.title == nil)
        #expect(narrowed.sections.first?.lines.map(\.name) == ["Johann Sebastian Bach"])
    }

    /// Without a heading nothing unfolds a section, so its rows show. The fold returns with the second section.
    @Test(arguments: [("bach", .today), ("beeth", .all)] as [(String, ListPage.Section.ID)])
    func aFoldedSectionShowsItsRowsWhileItStandsAlone(findText: String, folded: ListPage.Section.ID) {
        var visit = ListPageVisit(kind: .composers)
        visit.today = ["Johann Sebastian Bach"]
        var folds = SectionFolds()
        folds.toggle(folded.rawValue)
        func foldedSections() -> [ListPage.Section.ID] {
            let page = ListPage(index: index, listener: .init(), visit: visit, date: date)
            return page.sections.filter { $0.isFolded(in: folds) }.map(\.id)
        }
        #expect(foldedSections() == [folded])
        visit.findText = findText
        let alone = ListPage(index: index, listener: .init(), visit: visit, date: date)
        #expect(alone.sections.map(\.id) == [folded])
        #expect(alone.sections.first?.lines.count == 1)
        #expect(foldedSections().isEmpty)
        visit.findText = ""
        #expect(foldedSections() == [folded])
    }

    @Test func aFreshVisitRestoresItsInputsWithoutChangingTheRowOrTheStandardSettings() {
        var row = LibraryRowSetup(kind: .composers)
        row.conditions = [[.init(kind: .composer, name: "Frédéric Chopin")]]
        row.sort = .az
        let stored = row
        var visit = ListPageVisit(kind: .composers, conditions: row.searchConditions)
        let initial = ListPage(index: index, listener: .init(), visit: visit, date: date)
        #expect(initial.count == 1)
        visit.showAll()
        visit.form = .grid
        visit.sort = .heard
        visit.findText = "beeth"
        #expect(ListPage(index: index, listener: .init(), visit: visit, date: date).count == 1)
        #expect(row == stored)
        let fresh = ListPageVisit(kind: .composers, conditions: row.searchConditions)
        #expect(fresh.form == ListPageKind.composers.traits.defaultForm)
        #expect(fresh.sort == .az)
        #expect(fresh.findText.isEmpty)
        #expect(fresh.today.isEmpty)
        let again = ListPage(index: index, listener: .init(), visit: fresh, date: date)
        #expect(again.sections.first?.lines == initial.sections.first?.lines)
        #expect(again.sentence == initial.sentence)
        #expect(ListPage(index: index, listener: .init(), visit: .init(kind: .composers), date: date).count == 3)
    }

    @Test func aRowStartOpensFilteredAndResetFiltersLeavesSortAndToday() {
        let chopin = Search.Term(scope: .composers, name: "Frédéric Chopin")
        let start = ListPageStart(
            conditions: [.init(terms: [chopin])], sort: .heard, today: ["Frédéric Chopin", "Johann Sebastian Bach"])
        var visit = ListPageVisit(kind: .composers, start: start)
        #expect(visit.sort == .heard)
        #expect(visit.form == ListPageKind.composers.traits.defaultForm)
        let filtered = ListPage(index: index, listener: .init(), visit: visit, date: date)
        #expect(filtered.count == 1)
        #expect(filtered.sections.first?.lines.map(\.name) == ["Frédéric Chopin"])
        visit.showAll()
        #expect(visit.sort == .heard)
        let bare = ListPage(index: index, listener: .init(), visit: visit, date: date)
        #expect(bare.count == 3)
        #expect(bare.sections.map(\.title) == ["Today", "All others"])
        #expect(ListPageVisit(kind: .composers, start: .init()).sort == .az)
    }

    @Test func theSentenceNamesAKindOnceForItsTermsAndJoinsConditionsWithAnd() {
        let chopin = Search.Term(scope: .composers, name: "Frédéric Chopin")
        let bach = Search.Term(scope: .composers, name: "Johann Sebastian Bach")
        let piano = Search.Term(scope: .genres, name: "Piano")
        var visit = ListPageVisit(kind: .composers, conditions: [.init(terms: [chopin, bach])])
        let one = ListPage(index: index, listener: .init(), visit: visit, date: date)
        #expect(one.sentence.hasSuffix("; filtered by Composer is Frédéric Chopin or Johann Sebastian Bach"))
        visit.conditions = [.init(terms: [chopin, piano, bach]), .init(terms: [piano])]
        let two = ListPage(index: index, listener: .init(), visit: visit, date: date)
        #expect(
            two.sentence.hasSuffix(
                "; filtered by Composer is Frédéric Chopin or Genre is Piano or Composer is Johann Sebastian Bach"
                    + ", and Genre is Piano"))
    }

    @Test func theSheetCountsComposers() {
        let page = ListPage(index: index, listener: .init(), visit: .init(kind: .composers), date: date)
        #expect(page.resultsCount == "3\u{00A0}composers")
        let visit = ListPageVisit(kind: .composers, findText: "bach")
        #expect(ListPage(index: index, listener: .init(), visit: visit, date: date).resultsCount == "1\u{00A0}composer")
    }

    @Test func theEmptyMessageWaitsForTheFirstSync() {
        func empty(_ index: WorkIndex, find: String = "", isSyncing: Bool) -> ListPage.Empty? {
            let visit = ListPageVisit(kind: .composers, findText: find)
            return ListPage(index: index, listener: .init(), visit: visit, date: date, isSyncing: isSyncing).empty
        }
        #expect(empty(WorkIndex(), isSyncing: true) == nil)
        #expect(empty(WorkIndex(), isSyncing: false) == .library)
        #expect(empty(index, find: "nobody", isSyncing: true) == .matches)
        #expect(empty(index, isSyncing: false) == nil)
    }

    @Test func aGridFaceSpeaksItsFavouriteStateAndACoverAlsoItsLeadPerformer() throws {
        let face = PageLine.composer(try #require(index.composer(named: "Frédéric Chopin")))
        #expect(face.spokenValue(in: .grid) == L("Not a favourite"))
        #expect(face.spokenValue(in: .rich) == "\(L("Not a favourite")), \(face.factsText)")
        var recorded = song("one", composer: "Composer", work: "Suite")
        recorded.contributors = [.init(role: "performer", artist: .init(id: "p", name: "Person"))]
        let album = try #require(WorkIndex(songs: [recorded]).albums.first)
        let cover = PageLine.album(album, isFavourite: true)
        #expect(cover.spokenValue(in: .grid) == "\(L("Favourite")), Person")
    }

    @Test func sharedBuildersReturnTheFactsOfEachItemWithoutChoosingAForm() throws {
        var first = song("one", composer: "Composer", work: "Suite")
        first.contributors = [
            .init(role: "composer", artist: .init(id: "p", name: "Person")),
            .init(role: "conductor", artist: .init(id: "p", name: "Person")),
            .init(role: "performer", subRole: "Violin", artist: .init(id: "p", name: "Person")),
        ]
        var second = song("two", composer: "Composer", work: "Concerto")
        second.contributors = [.init(role: "performer", subRole: "violin", artist: .init(id: "p", name: "Person"))]
        let index = WorkIndex(songs: [first, second])
        let listener = ListPage.Listener(people: ["Person": .init(years: "born 1950", isFavourite: true)])
        let performer = try #require(index.performer(named: "Person"))
        let line = PageLine.performer(performer, listener: listener)
        #expect(line.name == "Person")
        #expect(
            line.facts == [
                "born\u{00A0}1950", "Violin", "Composer", "Conductor",
            ])
        #expect(line.count == .recordings(2))
        #expect(line.isFavourite)
        #expect(line.destination == .performer("Person"))
        let album = try #require(index.albums.first { $0.id == "one" })
        let albumLine = PageLine.album(album, isFavourite: true)
        #expect(albumLine.name == "Album one")
        #expect(albumLine.facts == ["Person"])
        #expect(albumLine.count == nil)
        #expect(albumLine.isFavourite)
        #expect(albumLine.destination == .album("one"))
        let work = try #require(index.composer(named: "Composer")?.works.first { $0.title == "Suite" })
        let recording = try #require(work.recordings.first)
        let recordingLine = PageLine.recording(recording, work: work, isFavourite: true)
        #expect(recordingLine.name == "Suite")
        #expect(recordingLine.facts == ["Composer", "Person"])
        #expect(recordingLine.destination == .recording(work: work.id, recording: recording.id))
        #expect(recordingLine.isFavourite)
        let value = PageLine.value("Piano", count: .works(4), destination: .genre("Piano"))
        #expect(value.name == "Piano")
        #expect(value.count == .works(4))
        #expect(value.picture == .none)
        #expect(value.destination == .genre("Piano"))
        let piano = ListPageStart(conditions: [.init(terms: [.init(scope: .roles, name: "Piano")])])
        let role = PageLine.value("Piano", count: .people(2), destination: .role(.performers(piano)))
        #expect(role.count == .people(2))
        #expect(role.count?.text == "2")
        #expect(role.count?.spoken == L("\(2) people"))
        #expect(role.destination.page == .performers(piano))
    }

    @Test func nameOrderUsesTaggedSortNamesBeforeTheSurnameFallback() {
        var first = song("first", composer: "First Person", work: "Suite")
        first.contributors = [
            .init(role: "composer", artist: .init(id: "first", name: "First Person", sortName: "Zed"))
        ]
        var second = song("second", composer: "Second Person", work: "Suite")
        second.contributors = [
            .init(role: "composer", artist: .init(id: "second", name: "Second Person", sortName: "Alpha"))
        ]
        let page = ListPage(
            index: WorkIndex(songs: [first, second]), listener: .init(), visit: .init(kind: .composers), date: date)
        #expect(page.sections.first?.lines.map(\.name) == ["Second Person", "First Person"])
    }

    @Test(arguments: [ListPageKind.composers, .performers, .albums, .recordings])
    func filteringInIndexOrderMatchesFilteringThenSorting(kind: ListPageKind) {
        var songs = SearchTests.songs
        songs[0].playCount = 1
        songs[0].played = "2026-01-01T12:00:00Z"
        songs[4].contributors?[0].artist.sortName = "AAA"
        let index = WorkIndex(songs: songs)
        let filters = SearchFilters(index: index)
        let listener = ListPage.Listener(
            people: [SearchTests.kubelik: .init(years: "1914–1996", isFavourite: true)],
            albums: ["Nocturnes"], isFavouriteRecording: { $0.album == "Nocturnes" })
        let conditions = [Search.Condition(terms: [.neverHeard])]
        for sort in kind.traits.sorts {
            let expected: [PageLine]
            switch kind {
            case .composers, .performers:
                let all = kind == .composers ? ListPage.composers(in: index) : ListPage.performers(in: index)
                expected = ListPage.people(
                    all.filter { !$0.item.isHeard }, by: sort, in: index, listener: listener
                ).map { $0.line(listener) }
            case .albums:
                expected = ListPage.albums(index.albums.filter { !$0.isHeard }, by: sort).map {
                    PageLine.album($0, isFavourite: listener.albums.contains($0.id))
                }
            case .recordings:
                expected = ListPage.recordings(
                    ListPage.recordings(in: index).filter { !$0.recording.isHeard }, by: sort
                ).map {
                    PageLine.recording(
                        $0.recording, work: $0.work, isFavourite: listener.isFavouriteRecording($0.recording))
                }
            default: return
            }
            // The first two people in reverse order stand in Today. The rest keep the page's sort.
            let today = kind.isPeople ? expected.prefix(2).reversed().map(\.name) : []
            let visit = ListPageVisit(kind: kind, conditions: conditions, today: today, sort: sort)
            let page = ListPage(index: index, listener: listener, visit: visit, date: date, searchFilters: filters)
            let first = today.compactMap { name in expected.first { $0.name == name } }
            let rest = expected.filter { !today.contains($0.name) }
            let sections = rest.isEmpty && !first.isEmpty ? [expected] : [first, rest].filter { !$0.isEmpty }
            #expect(page.sections.map(\.lines) == sections)
            #expect(page.sections.map(\.headingCount) == sections.map(\.count))
            let titles: [String?] = sections.count == 2 ? ["Today", "All others"] : sections.map { _ in nil }
            #expect(page.sections.map(\.title) == titles)
            #expect(page.count == expected.count)
            let pool = filters.pool(rows: page.findRows, people: page.findPeople, states: page.findStates)
            #expect(filters.count(conditions, in: pool) == expected.count)
        }
    }

    @Test func offeredFormsKeepEachPagesFixedDefault() {
        #expect(ListPageKind.composers.traits.forms == [.rich, .compact, .grid])
        #expect(ListPageKind.performers.traits.forms == [.rich, .compact, .grid])
        #expect(ListPageKind.albums.traits.forms == [.grid, .rich])
        #expect(ListPageKind.recordings.traits.forms == [.rich, .grid])
        #expect(ListPageKind.favourites.traits.forms == [.grouped])
        #expect(ListPageKind.genres.traits.forms.isEmpty)
        #expect(ListPageKind.roles.traits.forms.isEmpty)
        #expect(ListPageKind.albums.traits.defaultForm == .grid)
        #expect(ListPageKind.roles.traits.defaultForm == nil)
    }

    @Test func everyPageStartsItsSentenceWithItsOwnCount() {
        let expected: [(ListPageKind, String)] = [
            (.composers, "0\u{00A0}Composers"), (.performers, "0\u{00A0}Performers"), (.albums, "0\u{00A0}Albums"),
            (.recordings, "0\u{00A0}Recordings"), (.favourites, "0\u{00A0}favourites shown"),
            (.genres, "0\u{00A0}Genres"), (.roles, "0\u{00A0}Roles"),
        ]
        #expect(expected.map(\.0) == ListPageKind.allCases)
        for (kind, count) in expected {
            let page = ListPage(index: WorkIndex(), listener: .init(), visit: .init(kind: kind), date: date)
            #expect(page.sentence.hasPrefix(count + "; sorted by "))
            // Favourites says in its sentence that it shows none.
            #expect(page.empty == (kind == .favourites ? nil : .library))
        }
    }

    @Test func everyPageNamesWhatAToZCompares() {
        let expected: [(ListPageKind, String)] = [
            (.composers, "name"), (.performers, "name"), (.albums, "title"), (.recordings, "work"),
            (.favourites, "name"), (.genres, "name"), (.roles, "name"),
        ]
        #expect(expected.map(\.0) == ListPageKind.allCases)
        for (kind, order) in expected {
            let visit = ListPageVisit(kind: kind, sort: .az)
            let page = ListPage(index: WorkIndex(), listener: .init(), visit: visit, date: date)
            #expect(page.sentence.hasSuffix("; sorted by \(order)"), "\(kind)")
        }
    }

    @Test func peopleSortsStayFlatAndPutMissingValuesLast() {
        let listener = ListPage.Listener(people: [
            "Frédéric Chopin": .init(measures: .init(sitelinks: 100, pageViews: 100)),
            "Johann Sebastian Bach": .init(measures: .init(sitelinks: 10, pageViews: 10)),
        ])
        var visit = ListPageVisit(kind: .composers)
        visit.sort = .best
        let best = ListPage(index: index, listener: listener, visit: visit, date: date)
        #expect(best.sections.count == 1)
        #expect(best.sections.first?.title == nil)
        #expect(
            best.sections.first?.lines.map(\.name) == [
                "Frédéric Chopin", "Johann Sebastian Bach", "Ludwig van Beethoven",
            ])
        var songs = index.composers.flatMap(\.works).flatMap(\.recordings).flatMap(\.songs)
        for i in songs.indices where songs[i].composerName == "Ludwig van Beethoven" {
            songs[i].playCount = 1
            songs[i].played = "2026-10-01T00:00:00Z"
        }
        visit.sort = .heard
        let heard = ListPage(index: WorkIndex(songs: songs), listener: listener, visit: visit, date: date)
        #expect(heard.sections.count == 1)
        #expect(
            heard.sections.first?.lines.map(\.name) == [
                "Ludwig van Beethoven", "Johann Sebastian Bach", "Frédéric Chopin",
            ])
        #expect(heard.count == 3)
    }

    @Test func gridColumnsFollowTheTextSizeCategory() {
        let sizes: [DynamicTypeSize] = [
            .large, .xxxLarge, .accessibility1, .accessibility2, .accessibility3, .accessibility5,
        ]
        let faces = sizes.map { PageGrid.columnCount(covers: false, textSize: $0) }
        #expect(faces == [3, 3, 2, 2, 1, 1])
        let covers = sizes.map { PageGrid.columnCount(covers: true, textSize: $0) }
        #expect(covers == [2, 2, 2, 2, 1, 1])
    }

    private struct Item: Identifiable, Equatable { var id: String }

    @Test func gridRowsHoldOneLineOfCellsEach() {
        let items = ["a", "b", "c", "d", "e", "f", "g"].map(Item.init)
        let rows = PageGrid.rows(of: items, columns: 3)
        #expect(rows.map { $0.items.map(\.id) } == [["a", "b", "c"], ["d", "e", "f"], ["g"]])
        #expect(rows.map(\.isFirst) == [true, false, false])
        #expect(PageGrid.rows(of: items, columns: 1).count == items.count)
        #expect(PageGrid.rows(of: [Item](), columns: 3).isEmpty)
    }

    /// A row takes the ID of its first cell, so a cell that the page keeps also keeps its row.
    @Test func gridRowIdentityFollowsItsFirstCell() {
        let items = ["a", "b", "c", "d"].map(Item.init)
        #expect(PageGrid.rows(of: items, columns: 2).map(\.id) == ["a", "c"])
        #expect(PageGrid.rows(of: Array(items.dropFirst(2)), columns: 2).map(\.id) == ["c"])
    }

    @Test func gridCellWidthSharesTheRowAfterTheGaps() {
        #expect(PageGrid.cellWidth(row: 352, columns: 3, gap: 8) == 112)
        #expect(PageGrid.cellWidth(row: 352, columns: 1, gap: 8) == 352)
        #expect(PageGrid.cellWidth(row: 4, columns: 3, gap: 8) == 0)
    }

    /// Anna plays the piano on two recordings and conducts one; Bert plays the violin on one; Carl only composes.
    private var performerIndex: WorkIndex {
        var suite = song("s", composer: "Carl Composer", work: "Suite")
        suite.contributors = [
            .init(role: "composer", artist: .init(id: "c", name: "Carl Composer")),
            .init(role: "performer", subRole: "Piano", artist: .init(id: "a", name: "Anna Probe")),
        ]
        var concerto = song("c", composer: "Carl Composer", work: "Concerto")
        concerto.contributors = [
            .init(role: "composer", artist: .init(id: "c", name: "Carl Composer")),
            .init(role: "performer", subRole: "piano", artist: .init(id: "a", name: "Anna Probe")),
            .init(role: "performer", subRole: "Violin", artist: .init(id: "b", name: "Bert Test")),
        ]
        var sonata = song("o", composer: "Carl Composer", work: "Sonata")
        sonata.contributors = [
            .init(role: "composer", artist: .init(id: "c", name: "Carl Composer")),
            .init(role: "conductor", artist: .init(id: "a", name: "Anna Probe")),
        ]
        return WorkIndex(songs: [suite, concerto, sonata])
    }

    @Test func performersReturnTaggedRolesOptionalYearsAndRecordingCounts() throws {
        let listener = ListPage.Listener(people: ["Bert Test": .init(years: "born 1970", isFavourite: true)])
        let page = ListPage(index: performerIndex, listener: listener, visit: .init(kind: .performers), date: date)
        #expect(page.title == L("Performers"))
        #expect(page.forms == [.rich, .compact, .grid])
        #expect(page.sections.count == 1)
        #expect(page.sections.first?.title == nil)
        let lines = try #require(page.sections.first?.lines)
        #expect(lines.map(\.name) == ["Anna Probe", "Bert Test"])
        #expect(lines.map(\.count) == [.recordings(3), .recordings(1)])
        #expect(lines[0].facts == ["Piano", "Conductor"])
        #expect(lines[1].facts == ["born\u{00A0}1970", "Violin"])
        #expect(lines[1].isFavourite)
        #expect(lines.map(\.destination) == [.performer("Anna Probe"), .performer("Bert Test")])
        #expect(page.sentence == "2\u{00A0}Performers; sorted by name")
        #expect(page.resultsCount == "2\u{00A0}performers")
        let one = ListPage(
            index: performerIndex, listener: listener, visit: .init(kind: .performers, findText: "bert"), date: date)
        #expect(one.sentence == "1\u{00A0}Performer; sorted by name")
        #expect(one.resultsCount == "1\u{00A0}performer")
    }

    @Test func peopleFindReadsTheFactsOfARichLineAndTheNameOfACompactLineOrFace() {
        let listener = ListPage.Listener(people: ["Bert Test": .init(years: "born 1970")])
        func names(_ text: String, _ form: ListPageForm) -> [String] {
            ListPage(
                index: performerIndex, listener: listener, visit: .init(kind: .performers, findText: text, form: form),
                date: date
            ).sections.flatMap(\.lines).map(\.name)
        }
        #expect(names("piano", .rich) == ["Anna Probe"])
        #expect(names("1970", .rich) == ["Bert Test"])
        #expect(names("piano", .compact).isEmpty)
        #expect(names("piano", .grid).isEmpty)
        #expect(names("bert", .compact) == ["Bert Test"])
        #expect(names("bert", .grid) == ["Bert Test"])
        // The count of a line never matches.
        #expect(names("recordings", .rich).isEmpty)
    }

    @Test func sectionCountsNameTheLinesThatFindKeeps() {
        var visit = ListPageVisit(kind: .performers)
        visit.today = ["Bert Test"]
        let all = ListPage(index: performerIndex, listener: .init(), visit: visit, date: date)
        #expect(all.sectionCounts.map(\.label) == ["1 Today", "1 All others"])
        // Find empties "All others", so the sentence names one section and links none.
        visit.findText = "bert"
        let found = ListPage(index: performerIndex, listener: .init(), visit: visit, date: date)
        #expect(found.sections.map(\.id) == [.today])
        #expect(found.sectionCounts.isEmpty)
        #expect(found.sentence == "1\u{00A0}Performer; sorted by name")
        // Both sections keep a found line: the counts and their keys follow the found lines.
        var piano = song("p", composer: "Carl Composer", work: "Suite")
        piano.contributors = [
            .init(role: "composer", artist: .init(id: "c", name: "Carl Composer")),
            .init(role: "performer", subRole: "Piano", artist: .init(id: "a", name: "Anna Probe")),
            .init(role: "performer", subRole: "Piano", artist: .init(id: "b", name: "Bert Test")),
        ]
        visit.findText = "piano"
        let both = ListPage(index: WorkIndex(songs: [piano]), listener: .init(), visit: visit, date: date)
        #expect(both.sectionCounts.map(\.key) == ["today", "all"])
        #expect(both.sectionCounts.map(\.label) == ["1 Today", "1 All others"])
        #expect(both.sentence == "2\u{00A0}Performers: 1 Today, 1 All others; sorted by name")
    }

    @Test func theFilterSheetCountsTheRowsThatFindKeeps() {
        let rich = ListPage(
            index: performerIndex, listener: .init(), visit: .init(kind: .performers, findText: "piano"), date: date)
        #expect(rich.findRows.count == 1)
        let compact = ListPage(
            index: performerIndex, listener: .init(),
            visit: .init(kind: .performers, findText: "piano", form: .compact), date: date)
        #expect(compact.findRows.isEmpty)
    }

    @Test func theIndexRoleMapGivesTheRolesOfEachPerformerLine() throws {
        let map = WorkIndex.taggedRoles(in: performerIndex.composers)
        #expect(
            map["Anna Probe"] == [.init(label: "Piano", isAppWord: false), .init(label: "conductor", isAppWord: true)])
        #expect(map["Bert Test"] == [.init(label: "Violin", isAppWord: false)])
        let page = ListPage(index: performerIndex, listener: .init(), visit: .init(kind: .performers), date: date)
        let lines = try #require(page.sections.first?.lines)
        for performer in performerIndex.performers {
            #expect(performer.roles == map[performer.name])
            let line = try #require(lines.first { $0.name == performer.name })
            #expect(line.facts.count == performer.roles.count)
        }
    }

    @Test func performerConditionsAndEmptyStatesCountPerformers() {
        let violin = ListPageVisit(
            kind: .performers, conditions: [.init(terms: [.init(scope: .performers, name: "Bert Test")])])
        let filtered = ListPage(index: performerIndex, listener: .init(), visit: violin, date: date)
        // Anna plays on the concerto too, so a condition on Bert's recordings keeps both people.
        #expect(filtered.sections.first?.lines.map(\.name) == ["Anna Probe", "Bert Test"])
        #expect(filtered.sentence.hasSuffix("; filtered by Performer is Bert Test"))
        let none = ListPage(
            index: performerIndex, listener: .init(), visit: .init(kind: .performers, findText: "nobody"), date: date)
        #expect(none.empty == .matches)
        let bare = ListPage(index: index, listener: .init(), visit: .init(kind: .performers), date: date)
        #expect(bare.empty == .library)
        #expect(bare.sections.isEmpty)
    }

    @Test(arguments: [ListPageKind.composers, .performers])
    func everyPeopleSortIsFlatAndPutsMissingValuesLast(kind: ListPageKind) {
        let names =
            kind == .composers
            ? ["Johann Sebastian Bach", "Ludwig van Beethoven", "Frédéric Chopin"]
            : ["Anna Probe", "Bert Test", "Cleo Third"]
        var songs = (kind == .composers ? index : performerIndex).composers.flatMap(\.works).flatMap(\.recordings)
            .flatMap(\.songs)
        if kind == .performers {
            var third = song("t", composer: "Carl Composer", work: "Trio")
            third.contributors = [
                .init(role: "performer", subRole: "Cello", artist: .init(id: "t", name: "Cleo Third"))
            ]
            songs.append(third)
        }
        // The last name was heard; the second has a Best known value, the others none.
        let tags = { (song: Song) in song.contributors?.contains { $0.artist.name == names[2] } == true }
        for i in songs.indices where tags(songs[i]) {
            songs[i].playCount = 1
            songs[i].played = "2026-10-01T00:00:00Z"
        }
        let pool = WorkIndex(songs: songs)
        let listener = ListPage.Listener(people: [names[1]: .init(measures: .init(sitelinks: 10, pageViews: 10))])
        func order(_ sort: ListPageSort, today: [String] = []) -> [[String]] {
            let visit = ListPageVisit(kind: kind, today: today, sort: sort)
            return ListPage(index: pool, listener: listener, visit: visit, date: date).sections.map {
                $0.lines.map(\.name)
            }
        }
        #expect(order(.az) == [names])
        #expect(order(.best) == [[names[1], names[0], names[2]]])
        #expect(order(.heard) == [[names[2], names[0], names[1]]])
        let today = Array(names.reversed())
        #expect(order(.az, today: today) == [names])
        #expect(order(.best, today: today) == [[names[1], names[0], names[2]]])
        #expect(order(.heard, today: today) == [[names[2], names[0], names[1]]])
    }

    @Test func performerTodayUsesPageSortAloneAndRowOrderWithAllOthers() {
        var visit = ListPageVisit(kind: .performers)
        visit.today = ["Bert Test", "Bert Test", "Gone", "Anna Probe"]
        let page = ListPage(index: performerIndex, listener: .init(), visit: visit, date: date)
        // A single section has no heading, so its order follows the sentence.
        #expect(page.sections.map(\.title) == [nil])
        #expect(page.sections.map(\.id) == [.today])
        #expect(page.sections.first?.lines.map(\.name) == ["Anna Probe", "Bert Test"])
        #expect(page.count == 2)
        visit.today = ["Bert Test"]
        let split = ListPage(index: performerIndex, listener: .init(), visit: visit, date: date)
        #expect(split.sections.map(\.title) == ["Today", "All others"])
        #expect(split.sections.map { $0.lines.map(\.name) } == [["Bert Test"], ["Anna Probe"]])
        #expect(split.sentence == "2\u{00A0}Performers: 1 Today, 1 All others; sorted by name")
        #expect(
            split.sectionCounts == [.init(label: "1 Today", key: "today"), .init(label: "1 All others", key: "all")])
        #expect(page.sectionCounts.isEmpty)
        #expect(page.sentence == "2\u{00A0}Performers; sorted by name")
    }

    /// Four classical albums and one pop album that the classical filter keeps out. Symphonies was added last and
    /// has no year; Ballades has no added date; only the Cello Suites were heard.
    private var albumIndex: WorkIndex {
        func track(
            _ album: String, composer: String, lead: String, year: Int?, added: String?, played: String? = nil,
            genre: String = "Classical"
        ) -> Song {
            Song(
                id: album, title: "Track of \(album)", album: album, albumId: "album-\(album)",
                displayAlbumArtist: "Label", track: 1, discNumber: 1, year: year, genre: genre,
                displayComposer: composer,
                contributors: [
                    .init(role: "composer", artist: .init(id: composer, name: composer)),
                    .init(role: "conductor", artist: .init(id: lead, name: lead)),
                ], playCount: played == nil ? nil : 1, created: added, played: played)
        }
        let songs = [
            track(
                "Cello Suites", composer: "Johann Sebastian Bach", lead: "Pieter Wispelwey", year: 1990,
                added: "2026-09-01T10:00:00Z", played: "2026-10-05T08:00:00Z"),
            track(
                "Nocturnes", composer: "Frédéric Chopin", lead: "Maria João Pires", year: 2010,
                added: "2026-09-03T10:00:00Z"),
            track(
                "Symphonies", composer: "Johannes Brahms", lead: "Claudio Abbado", year: nil,
                added: "2026-09-05T10:00:00Z"),
            track("Ballades", composer: "Frédéric Chopin", lead: "Krystian Zimerman", year: 2005, added: nil),
            track(
                "Pop Hits", composer: "Pop Writer", lead: "Pop Band", year: 2020, added: "2026-09-09T10:00:00Z",
                genre: "Pop"),
        ]
        return WorkIndex(songs: ClassicalFilter([[.genreContains("Classical")]]).classical(songs))
    }

    private func albums(_ visit: ListPageVisit, listener: ListPage.Listener = .init()) -> [String] {
        ListPage(index: albumIndex, listener: listener, visit: visit, date: date).sections.flatMap(\.lines).map(\.name)
    }

    @Test func albumsListClassicalAlbumsNewestAddedFirstAsCoversWithLeadAndYear() throws {
        let cello = try #require(albumIndex.albums.first { $0.title == "Cello Suites" })
        let visit = ListPageVisit(kind: .albums)
        #expect(visit.sort == .newest)
        #expect(visit.form == .grid)
        let page = ListPage(
            index: albumIndex, listener: .init(albums: [cello.id]), visit: visit, date: date)
        #expect(page.title == L("Albums"))
        #expect(page.forms == [.grid, .rich])
        #expect(page.sorts == [.newest, .az, .year, .heard])
        #expect(page.sections.count == 1)
        #expect(page.sections.first?.title == nil)
        let lines = try #require(page.sections.first?.lines)
        #expect(lines.map(\.name) == ["Symphonies", "Nocturnes", "Cello Suites", "Ballades"])
        #expect(lines[0].facts == ["Claudio Abbado"])
        #expect(lines[2].facts == ["Pieter Wispelwey", "1990"])
        #expect(lines[2].count == nil)
        #expect(lines[2].isFavourite)
        #expect(!lines[0].isFavourite)
        #expect(lines[2].destination == .album(cello.id))
        #expect(lines[2].picture == .cover(cello.tracks.first))
        #expect(page.sentence == "4\u{00A0}Albums; sorted by date added")
        #expect(page.resultsCount == "4\u{00A0}Albums")
    }

    @Test func everyAlbumSortIsFlatAndPutsItemsWithoutTheirDateLastInTitleOrder() {
        func order(_ sort: ListPageSort) -> [String] {
            var visit = ListPageVisit(kind: .albums)
            visit.sort = sort
            let page = ListPage(index: albumIndex, listener: .init(), visit: visit, date: date)
            #expect(page.sections.count == 1)
            #expect(page.sections.first?.title == nil)
            return albums(visit)
        }
        #expect(order(.newest) == ["Symphonies", "Nocturnes", "Cello Suites", "Ballades"])
        #expect(order(.az) == ["Ballades", "Cello Suites", "Nocturnes", "Symphonies"])
        #expect(order(.year) == ["Nocturnes", "Ballades", "Cello Suites", "Symphonies"])
        #expect(order(.heard) == ["Cello Suites", "Ballades", "Nocturnes", "Symphonies"])
        let sentences = [ListPageSort.az, .year, .heard].map { sort -> String in
            var visit = ListPageVisit(kind: .albums)
            visit.sort = sort
            return ListPage(index: albumIndex, listener: .init(), visit: visit, date: date).sentence
        }
        #expect(
            sentences == [
                "4\u{00A0}Albums; sorted by title", "4\u{00A0}Albums; sorted by year",
                "4\u{00A0}Albums; sorted by last heard",
            ])
    }

    @Test func albumFindMatchesTitleAndFactsAndConditionsNarrowTheAlbums() {
        #expect(albums(.init(kind: .albums, findText: "noct")) == ["Nocturnes"])
        // A cover cell and a rich line both show the lead performer and the year.
        for form in ListPageKind.albums.traits.forms {
            #expect(albums(.init(kind: .albums, findText: "Pires", form: form)) == ["Nocturnes"])
            #expect(albums(.init(kind: .albums, findText: "1990", form: form)) == ["Cello Suites"])
        }
        #expect(albums(.init(kind: .albums, findText: "Label")).isEmpty)
        let one = ListPage(
            index: albumIndex, listener: .init(), visit: .init(kind: .albums, findText: "noct"), date: date)
        #expect(one.sentence == "1\u{00A0}Album; sorted by date added")
        #expect(one.resultsCount == "1\u{00A0}Album")
        let chopin = ListPageVisit(
            kind: .albums, conditions: [.init(terms: [.init(scope: .composers, name: "Frédéric Chopin")])])
        #expect(albums(chopin) == ["Nocturnes", "Ballades"])
        let filtered = ListPage(index: albumIndex, listener: .init(), visit: chopin, date: date)
        #expect(filtered.sentence == "2\u{00A0}Albums; sorted by date added; filtered by Composer is Frédéric Chopin")
        var today = ListPageVisit(kind: .albums)
        today.today = ["Nocturnes"]
        #expect(ListPage(index: albumIndex, listener: .init(), visit: today, date: date).sections.map(\.title) == [nil])
    }

    @Test func albumEmptyStatesTellAnEmptyLibraryFromNoMatches() {
        let none = ListPage(
            index: albumIndex, listener: .init(), visit: .init(kind: .albums, findText: "zzzz"), date: date)
        #expect(none.empty == .matches)
        #expect(none.sections.isEmpty)
        let bare = ListPage(index: WorkIndex(), listener: .init(), visit: .init(kind: .albums), date: date)
        #expect(bare.empty == .library)
    }

    @Test func aRowStartKeepsTheAlbumSortWhereThePageOffersIt() {
        #expect(ListPageVisit(kind: .albums, start: .init()).sort == .newest)
        #expect(ListPageVisit(kind: .albums, start: .init(sort: .az)).sort == .az)
        #expect(ListPageVisit(kind: .albums, start: .init(sort: .best)).sort == .newest)
        #expect(ListPageVisit(kind: .composers, start: .init()).sort == .az)
        #expect(ListPageVisit(kind: .albums, start: .init()).form == .grid)
    }

    /// Six recordings. Ballade, Nocturnes and the Cello Suite were heard around midnight between two days. Of the three
    /// movements of the Symphony only one was played, so it is not heard. Recital has no work tag. Boulez conducts his
    /// own Notations.
    private var recordingIndex: WorkIndex {
        func track(
            _ id: String, work: String?, album: String, composer: String, lead: String, played: String? = nil,
            movement: Int = 1, of total: Int = 1
        ) -> Song {
            Song(
                id: id, title: "Track \(id)", album: album, albumId: "album-\(album)", displayAlbumArtist: "Label",
                track: movement, discNumber: 1, displayComposer: composer,
                contributors: [
                    .init(role: "composer", artist: .init(id: composer, name: composer)),
                    .init(role: "conductor", artist: .init(id: lead, name: lead)),
                ], works: work.map { [.init(name: $0)] },
                movements: total > 1 ? [.init(name: "Movement \(movement)", number: movement, count: total)] : nil,
                playCount: played == nil ? nil : 1, played: played)
        }
        let symphony = (1...3).map {
            track(
                "brahms\($0)", work: "Symphony No. 4", album: "Brahms Symphonies", composer: "Johannes Brahms",
                lead: "Claudio Abbado", played: $0 == 1 ? "2026-10-07T12:00:00Z" : nil, movement: $0, of: 3)
        }
        return WorkIndex(
            songs: [
                track(
                    "bach", work: "Cello Suite No. 1", album: "Cello Suites", composer: "Johann Sebastian Bach",
                    lead: "Pieter Wispelwey", played: "2026-10-05T08:00:00Z"),
                track(
                    "noct", work: "Nocturnes", album: "Nocturnes", composer: "Frédéric Chopin",
                    lead: "Maria João Pires", played: "2026-10-05T23:59:00Z"),
                track(
                    "ballade", work: "Ballade No. 1", album: "Ballades", composer: "Frédéric Chopin",
                    lead: "Krystian Zimerman", played: "2026-10-06T00:01:00Z"),
                track(
                    "boulez", work: "Notations", album: "Boulez", composer: "Pierre Boulez", lead: "Pierre Boulez"),
                track("recital", work: nil, album: "Recital", composer: "Clara Schumann", lead: "Lise de la Salle"),
            ] + symphony)
    }

    private func recordings(_ visit: ListPageVisit, listener: ListPage.Listener = .init()) -> [String] {
        ListPage(index: recordingIndex, listener: listener, visit: visit, date: date).sections.flatMap(\.lines)
            .map(\.name)
    }

    @Test func recordingsListEveryRecordingLastHeardFirstWithWorkComposerAndLead() throws {
        let work = try #require(recordingIndex.composers.flatMap(\.works).first { $0.title == "Cello Suite No. 1" })
        let suite = try #require(work.recordings.first)
        let visit = ListPageVisit(kind: .recordings)
        #expect(visit.sort == .heard)
        #expect(visit.form == .rich)
        let page = ListPage(
            index: recordingIndex, listener: .init(isFavouriteRecording: { $0.id == suite.id }), visit: visit,
            date: date)
        #expect(page.title == L("Recordings"))
        #expect(page.forms == [.rich, .grid])
        #expect(page.sorts == [.heard, .az])
        let lines = try #require(page.sections.first?.lines)
        #expect(
            lines.map(\.name) == [
                "Ballade No. 1", "Nocturnes", "Cello Suite No. 1", "Notations", "Recital", "Symphony No. 4",
            ])
        #expect(lines[2].facts == ["Johann Sebastian Bach", "Pieter Wispelwey"])
        #expect(lines[2].count == nil)
        #expect(lines[2].isFavourite)
        #expect(!lines[0].isFavourite)
        #expect(lines[2].destination == .recording(work: work.id, recording: suite.id))
        #expect(lines[2].picture == .cover(suite.songs.first))
        // A composer who leads the recording is named once.
        #expect(lines[3].facts == ["Pierre Boulez"])
        // Without a work tag, the album title stands for the work.
        #expect(lines[4].facts == ["Clara Schumann", "Lise de la Salle"])
        #expect(page.sentence == "6\u{00A0}Recordings; sorted by last heard")
        #expect(page.resultsCount == "6\u{00A0}Recordings")
    }

    /// The approved specimen draws every sort as one flat list without headings, so Last heard has no day sections.
    @Test func lastHeardIsOneFlatListAcrossDayBoundariesForAnyDate() {
        for date in [date, Date(timeIntervalSince1970: 1_791_331_200)] {
            let page = ListPage(index: recordingIndex, listener: .init(), visit: .init(kind: .recordings), date: date)
            #expect(page.sections.count == 1)
            #expect(page.sections.first?.title == nil)
            #expect(
                page.sections.first?.lines.prefix(3).map(\.name) == ["Ballade No. 1", "Nocturnes", "Cello Suite No. 1"])
        }
        var today = ListPageVisit(kind: .recordings)
        today.today = ["Nocturnes"]
        #expect(
            ListPage(index: recordingIndex, listener: .init(), visit: today, date: date).sections.map(\.title) == [nil])
    }

    @Test func recordingsAToZSortByWorkTitle() {
        var visit = ListPageVisit(kind: .recordings)
        visit.sort = .az
        #expect(
            recordings(visit) == [
                "Ballade No. 1", "Cello Suite No. 1", "Nocturnes", "Notations", "Recital", "Symphony No. 4",
            ])
        let page = ListPage(index: recordingIndex, listener: .init(), visit: visit, date: date)
        #expect(page.sentence == "6\u{00A0}Recordings; sorted by work")
    }

    @Test func recordingFindMatchesTitleAndFactsAndConditionsNarrowTheRecordings() {
        #expect(recordings(.init(kind: .recordings, findText: "noct")) == ["Nocturnes"])
        for form in ListPageKind.recordings.traits.forms {
            #expect(recordings(.init(kind: .recordings, findText: "Pires", form: form)) == ["Nocturnes"])
            #expect(
                recordings(.init(kind: .recordings, findText: "chopin", form: form)) == ["Ballade No. 1", "Nocturnes"])
        }
        #expect(recordings(.init(kind: .recordings, findText: "Track")).isEmpty)
        let one = ListPage(
            index: recordingIndex, listener: .init(), visit: .init(kind: .recordings, findText: "noct"), date: date)
        #expect(one.sentence == "1\u{00A0}Recording; sorted by last heard")
        #expect(one.resultsCount == "1\u{00A0}Recording")
        let chopin = ListPageVisit(
            kind: .recordings, conditions: [.init(terms: [.init(scope: .composers, name: "Frédéric Chopin")])])
        #expect(recordings(chopin) == ["Ballade No. 1", "Nocturnes"])
        let filtered = ListPage(index: recordingIndex, listener: .init(), visit: chopin, date: date)
        #expect(
            filtered.sentence == "2\u{00A0}Recordings; sorted by last heard; filtered by Composer is Frédéric Chopin")
        #expect(filtered.findRows.count == 6)
        #expect(filtered.findRows.allSatisfy { $0.count == 1 })
    }

    /// The page reads favourite state in its own pass: one question for each line, and no list of favourites.
    @Test func recordingPageAsksFavouriteStateOncePerLineInItsOnePass() {
        final class Asked { var ids: [String] = [] }
        let asked = Asked()
        let listener = ListPage.Listener(isFavouriteRecording: {
            asked.ids.append($0.id)
            return false
        })
        let all = ListPage(index: recordingIndex, listener: listener, visit: .init(kind: .recordings), date: date)
        let lines = all.sections.flatMap(\.lines)
        #expect(asked.ids.count == lines.count)
        #expect(Set(asked.ids).count == lines.count)
        asked.ids = []
        _ = ListPage(
            index: recordingIndex, listener: listener, visit: .init(kind: .recordings, findText: "noct"), date: date)
        #expect(asked.ids.count == 1)
    }

    @Test func recordingEmptyStatesTellAnEmptyLibraryFromNoMatches() {
        let none = ListPage(
            index: recordingIndex, listener: .init(), visit: .init(kind: .recordings, findText: "zzzz"), date: date)
        #expect(none.empty == .matches)
        #expect(none.sections.isEmpty)
        let bare = ListPage(index: WorkIndex(), listener: .init(), visit: .init(kind: .recordings), date: date)
        #expect(bare.empty == .library)
    }

    @Test func aRowStartKeepsTheRecordingSortWhereThePageOffersIt() {
        #expect(ListPageVisit(kind: .recordings, start: .init()).sort == .heard)
        #expect(ListPageVisit(kind: .recordings, start: .init(sort: .az)).sort == .az)
        #expect(ListPageVisit(kind: .recordings, start: .init(sort: .best)).sort == .heard)
    }

    /// Chopin and two performers are favourites, with two works, two recordings and one album. Bach and Brahms carry
    /// a favourite work or recording without being favourites themselves.
    private func favouritesListener(measures: [String: BestKnown.Measures] = [:]) throws -> ListPage.Listener {
        let works = recordingIndex.composers.flatMap(\.works)
        let suite = try #require(works.first { $0.title == "Cello Suite No. 1" })
        let ballade = try #require(works.first { $0.title == "Ballade No. 1" })
        let starred = Set(
            works.filter { ["Nocturnes", "Symphony No. 4"].contains($0.title) }.flatMap(\.recordings).map(\.id))
        let album = try #require(recordingIndex.albums.first { $0.title == "Ballades" })
        var people: [String: ListPage.Listener.Person] = [:]
        for name in ["Frédéric Chopin", "Johann Sebastian Bach"] {
            people[name] = .init(isFavourite: name == "Frédéric Chopin", measures: measures[name])
        }
        var performers: [String: ListPage.Listener.Person] = [:]
        for name in ["Maria João Pires", "Claudio Abbado"] {
            performers[name] = .init(isFavourite: true, measures: measures[name])
        }
        return ListPage.Listener(
            people: people, albums: [album.id], isFavouriteRecording: { starred.contains($0.id) },
            performers: performers, works: [suite.id, ballade.id])
    }

    @Test func favouritesGroupWorksAndRecordingsUnderTheirComposerAndListAlbumsAndPerformers() throws {
        let page = ListPage(
            index: recordingIndex, listener: try favouritesListener(), visit: .init(kind: .favourites), date: date)
        #expect(page.title == L("Favourites"))
        #expect(page.forms == [.grouped])
        #expect(page.sorts == [.az, .best])
        #expect(page.sections.map(\.id) == [.composers, .albums, .performers])
        #expect(page.sections.map(\.title) == ["Composers", "Albums", "Performers"])
        // The heading counts the favourite composers, not the composers that only carry a favourite.
        #expect(page.sections.map(\.headingCount) == [1, 1, 2])
        #expect(page.sections.map(\.form) == [.grouped, .rich, .rich])
        let heads = page.sections[0].lines
        #expect(heads.map(\.name) == ["Frédéric Chopin", "Johann Sebastian Bach", "Johannes Brahms"])
        #expect(heads.map(\.isFavourite) == [true, false, false])
        #expect(heads[0].count == .works(2))
        #expect(heads[0].children.map(\.name) == ["Ballade No. 1", "Nocturnes"])
        #expect(heads[0].children.map(\.isFavourite) == [true, false])
        #expect(heads[0].children.allSatisfy { $0.facts.isEmpty && $0.count == nil && $0.picture == .none })
        #expect(heads[0].children[0].children.isEmpty)
        let nocturnes = try #require(recordingIndex.composers.flatMap(\.works).first { $0.title == "Nocturnes" })
        let recording = try #require(heads[0].children[1].children.first)
        #expect(recording.name == "Maria João Pires")
        #expect(recording.isFavourite)
        #expect(recording.destination == .recording(work: nocturnes.id, recording: nocturnes.recordings[0].id))
        #expect(heads[1].children.map(\.name) == ["Cello Suite No. 1"])
        #expect(heads[2].children.map { $0.children.map(\.name) } == [["Claudio Abbado"]])
        #expect(page.sections[1].lines.map(\.name) == ["Ballades"])
        #expect(page.sections[1].lines.allSatisfy { $0.isFavourite })
        #expect(page.sections[2].lines.map(\.name) == ["Claudio Abbado", "Maria João Pires"])
        #expect(page.sections[2].lines.allSatisfy { $0.isFavourite })
        #expect(page.count == 8)
        #expect(
            page.sentence
                == "8\u{00A0}favourites shown: 1\u{00A0}Composer, 2\u{00A0}Works, 2\u{00A0}Recordings, 1\u{00A0}Album, "
                + "2\u{00A0}Performers; sorted by name")
        // Works and Recordings stand in the composer groups, so only the other counts link.
        #expect(page.sectionCounts.map(\.key) == ["composers", "albums", "performers"])
        #expect(page.empty == nil)
    }

    /// Three composers carry four works. Each work is a row of its own; its recordings stand in that row.
    @Test func eachSectionCountsItsRows() throws {
        let page = ListPage(
            index: recordingIndex, listener: try favouritesListener(), visit: .init(kind: .favourites), date: date)
        #expect(page.sectionRows.map(\.key) == ["composers", "albums", "performers"])
        #expect(page.sectionRows.map(\.count) == [7, 1, 2])
    }

    @Test func favouritesBestKnownSortsOnlyThePeople() throws {
        let measures: [String: BestKnown.Measures] = [
            "Johann Sebastian Bach": .init(sitelinks: 100, pageViews: 100),
            "Frédéric Chopin": .init(sitelinks: 10, pageViews: 10),
            "Maria João Pires": .init(sitelinks: 100, pageViews: 100),
            "Claudio Abbado": .init(sitelinks: 10, pageViews: 10),
        ]
        var listener = try favouritesListener(measures: measures)
        listener.people["Johann Sebastian Bach"]?.isFavourite = true
        var visit = ListPageVisit(kind: .favourites)
        visit.sort = .best
        let page = ListPage(index: recordingIndex, listener: listener, visit: visit, date: date)
        #expect(
            page.sections[0].lines.map(\.name) == ["Johann Sebastian Bach", "Frédéric Chopin", "Johannes Brahms"])
        #expect(page.sections[0].lines[1].children.map(\.name) == ["Ballade No. 1", "Nocturnes"])
        #expect(page.sections[2].lines.map(\.name) == ["Maria João Pires", "Claudio Abbado"])
        #expect(page.sentence.hasSuffix("; sorted by best known"))
    }

    @Test func favouritesFindKeepsEachItemByItsOwnTextAndNamesOnlyTypesWithResults() throws {
        let listener = try favouritesListener()
        let page = ListPage(
            index: recordingIndex, listener: listener, visit: .init(kind: .favourites, findText: "pires"), date: date)
        // The recording finds its lead; its composer and work only carry it.
        let heads = try #require(page.sections.first?.lines)
        #expect(heads.map(\.name) == ["Frédéric Chopin"])
        #expect(!heads[0].isFavourite)
        #expect(heads[0].children.map(\.name) == ["Nocturnes"])
        #expect(page.sections.map(\.id) == [.composers, .performers])
        #expect(page.sections.map(\.headingCount) == [0, 1])
        #expect(page.count == 2)
        #expect(page.sentence == "2\u{00A0}favourites shown: 1\u{00A0}Recording, 1\u{00A0}Performer; sorted by name")
        // No composer is a favourite here, so the sentence names no Composers count to link.
        #expect(page.sectionCounts.map(\.key) == ["performers"])
        let none = ListPage(
            index: recordingIndex, listener: listener, visit: .init(kind: .favourites, findText: "zzzz"), date: date)
        #expect(none.sections.isEmpty)
        #expect(none.sentence == "0\u{00A0}favourites shown; sorted by name")
        #expect(none.empty == nil)
        let chopin = ListPageVisit(
            kind: .favourites, conditions: [.init(terms: [.init(scope: .composers, name: "Frédéric Chopin")])])
        let filtered = ListPage(index: recordingIndex, listener: listener, visit: chopin, date: date)
        #expect(filtered.sections.map(\.id) == [.composers, .albums, .performers])
        #expect(filtered.sections[0].lines.map(\.name) == ["Frédéric Chopin"])
        #expect(filtered.sections[2].lines.map(\.name) == ["Maria João Pires"])
        #expect(filtered.count == 5)
        #expect(filtered.resultsCount == "5\u{00A0}results")
    }

    /// The part without a composer has no recording page, so its album stands for it, also for conditions. The mark
    /// stays the album's own, because the swipe of the line changes that star.
    @Test @MainActor func favouritesListTheAlbumOfAFavouriteUncreditedPartOnce() throws {
        let songs = [("c", "Frédéric Chopin"), ("u1", ""), ("u2", "")].enumerated().map { position, track in
            LibraryPageTests.song(
                track.0, composer: track.1, work: "Work \(track.0)", album: "Recital", conductor: "Lead",
                track: position + 1)
        }
        let index = WorkIndex(songs: songs)
        let album = try #require(index.albums.first)
        func page(
            starred: Set<String>, albums: Set<String> = [], find: String = "", composer: String? = nil
        ) -> ListPage {
            let terms = composer.map { [Search.Term(scope: .composers, name: $0)] } ?? []
            let conditions = terms.isEmpty ? [] : [Search.Condition(terms: terms)]
            return ListPage(
                index: index,
                listener: .init(albums: albums, isFavouriteRecording: { $0.isFavourite(starred: starred) }),
                visit: .init(kind: .favourites, conditions: conditions, findText: find), date: date)
        }
        let both = page(starred: ["u1", "u2"])
        #expect(both.sections.map(\.id) == [.albums])
        #expect(both.sections.first?.lines.map(\.destination) == [.album(album.id)])
        #expect(both.sections.first?.lines.map(\.isFavourite) == [false])
        #expect(both.count == 1)
        #expect(both.sentence == "1\u{00A0}favourite shown: 1\u{00A0}Album; sorted by name")
        #expect(page(starred: ["u1"], find: "recital").count == 1)
        #expect(page(starred: ["u1"], find: "zzzz").count == 0)
        #expect(page(starred: ["u1"], composer: "Frédéric Chopin").count == 0)
        let starredAlbum = page(starred: ["u1"], albums: [album.id])
        #expect(starredAlbum.sections.first?.lines.map(\.isFavourite) == [true])
        #expect(starredAlbum.count == 1)
        #expect(page(starred: ["c"]).sections.map(\.id) == [.composers])
        #expect(page(starred: []).count == 0)
    }

    @Test func aRoleOnFavouritesKeepsOnlyThePerformersWhoHoldIt() {
        let listener = ListPage.Listener(
            people: ["Carl Composer": .init(isFavourite: true)],
            performers: ["Anna Probe": .init(isFavourite: true), "Bert Test": .init(isFavourite: true)])
        func page(_ conditions: [Search.Condition]) -> ListPage {
            ListPage(
                index: performerIndex, listener: listener, visit: .init(kind: .favourites, conditions: conditions),
                date: date)
        }
        let role = Search.Term(scope: .roles, name: "Piano")
        let piano = page([.init(terms: [role])])
        // Bert plays the violin on a recording that Anna plays the piano on. A composer passes on the recording.
        #expect(piano.sections.map { $0.lines.map(\.name) } == [["Carl Composer"], ["Anna Probe"]])
        #expect(piano.count == 2)
        // The sheet offers the role with the count that the page then shows.
        let all = page([])
        #expect(all.count == 3)
        let filters = SearchFilters(index: performerIndex)
        let choices = filters.choices(
            in: .roles, conditions: [], pool: filters.pool(rows: all.findRows, people: all.findPeople))
        #expect(choices.first { $0.term == role }?.count == 2)
    }

    @Test func oneSectionCountLinksWhenThePageLinksIt() {
        let one = [SectionCount(label: "1\u{00A0}Album", key: "albums")]
        let summary = ListPageSummary.text(
            "1\u{00A0}favourites shown: 1\u{00A0}Album; sorted by name", counts: one, canReset: false,
            style: .init(tint: .red, contrast: .standard))
        let links = summary.runs.compactMap { run in run.link.map { _ in String(summary[run.range].characters) } }
        #expect(links == ["1\u{00A0}Album"])
    }

    private func song(_ id: String, composer: String, work: String) -> Song {
        Song(
            id: id, title: "Movement", album: "Album \(id)", albumId: id,
            displayComposer: composer,
            contributors: [.init(role: "composer", artist: .init(id: composer, name: composer))],
            works: [.init(name: work)])
    }
}
