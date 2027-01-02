import Foundation
import Testing

@testable import Klassik

@MainActor
struct LibraryPageTests {
    @Test func peopleCardsKeepPluralQuantitiesForTheView() throws {
        let index = WorkIndex(songs: [
            Self.song("a", composer: "Composer", work: "First", conductor: "Performer"),
            Self.song("b", composer: "Composer", work: "Second", conductor: "Performer"),
        ])
        let page = Self.page(rows: [row(.composers), row(.performers)], index: index)
        #expect(try #require(page.sections[0].cards.first).fact == .works(2))
        #expect(try #require(page.sections[1].cards.first).fact == .recordings(2))
    }

    @Test func bestKnownUsesSeparatePeopleMediansAndPutsMissingDataLast() throws {
        let index = WorkIndex(songs: [
            Self.song("a", composer: "A", conductor: "A"),
            Self.song("b", composer: "B", conductor: "B"),
            Self.song("c", composer: "C", conductor: "C"),
            Self.song("d", composer: "D", conductor: "D"),
        ])
        let people = BestKnown.People(
            composers: [
                "B": .init(sitelinks: 100, pageViews: 1),
                "C": .init(sitelinks: 1, pageViews: 100),
                "D": .init(sitelinks: 1, pageViews: 1),
            ],
            performers: [
                "B": .init(sitelinks: 1, pageViews: 100),
                "C": .init(sitelinks: 100, pageViews: 1),
                "D": .init(sitelinks: 100, pageViews: 1),
            ])
        let page = LibraryPage(
            index: index, favourites: .init(),
            rows: [row(.composers) { $0.sort = .best }, row(.performers) { $0.sort = .best }],
            date: .now, people: people)
        #expect(page.sections[0].cards.map(\.name) == ["B", "C", "D", "A"])
        #expect(page.sections[1].cards.map(\.name) == ["B", "C", "D", "A"])
        #expect(page.sections[0].title == L("Best known composers"))
        #expect(page.sections[0].cards.allSatisfy { $0.fact == .works(1) })
    }

    @Test func bestKnownPutsAPersonWithOneMeasureAboveAPersonWithoutData() {
        let index = WorkIndex(songs: [
            Self.song("a", composer: "A"), Self.song("b", composer: "B"), Self.song("c", composer: "C"),
        ])
        let people = BestKnown.People(composers: [
            "A": .init(), "B": .init(sitelinks: 1, pageViews: 1), "C": .init(sitelinks: 100),
        ])
        let page = LibraryPage(
            index: index, favourites: .init(), rows: [row(.composers) { $0.sort = .best }], date: .now, people: people)
        #expect(page.sections[0].cards.map(\.name) == ["C", "B", "A"])
    }

    @Test func firstRowWorkPriorityFollowsBestKnownAsFactsArrive() {
        let index = WorkIndex(songs: [
            Self.song("a", composer: "A", work: "First"), Self.song("b", composer: "B", work: "Second"),
        ])
        let rows = [row(.composers) { $0.sort = .best }]
        let before = LibraryPage(index: index, favourites: .init(), rows: rows, date: .now)
        #expect(before.sections.first?.cards.map(\.name) == ["A", "B"])
        let people = BestKnown.People(composers: ["B": .init(sitelinks: 100)])
        let after = LibraryPage(index: index, favourites: .init(), rows: rows, date: .now, people: people)
        #expect(after.sections.first?.cards.map(\.name) == ["B", "A"])
        #expect(before.firstRowWorks(in: index) == index.composers.flatMap(\.works).map(\.id))
        #expect(after.firstRowWorks(in: index) == index.composers.reversed().flatMap(\.works).map(\.id))
    }

    @Test func bestKnownIsAnOptInChoiceForPeopleOnly() {
        for kind in [LibraryRowKind.composers, .performers] {
            var setup = LibraryRowSetup(kind: kind)
            #expect(setup.sort == .random)
            #expect(setup.choices(for: .sort).contains { $0.id == "best" })
            setup.choose("best", for: .sort)
            #expect(setup.sort == .best)
        }
        #expect(!LibraryRowSetup(kind: .albums).choices(for: .sort).contains { $0.id == "best" })
    }

    /// Onboarding offers the ten composers with the most works. Names decide a tie, and Unknown Composer never shows.
    @Test func theFirstComposersAreTheTenWithTheMostWorks() throws {
        var songs = (1...11).map { Self.song("a\($0)", composer: Self.composerName($0), work: "First") }
        songs += [11, 5].map { Self.song("b\($0)", composer: Self.composerName($0), work: "Second") }
        songs.append(Self.song("c5", composer: Self.composerName(5), work: "Third"))
        songs += (1...4).map { Self.song("u\($0)", composer: Song.unknownComposer, work: "Work \($0)") }
        let row = try #require(LibraryPage.firstComposerRow(in: WorkIndex(songs: songs)))
        let expected = [5, 11, 1, 2, 3, 4, 6, 7, 8, 9].map { Self.composerName($0) }
        #expect(row.cards.map(\.name) == expected)
        #expect(row.cards.prefix(3).map(\.fact) == [.works(3), .works(2), .works(1)])
        #expect(row.cards.first?.page == .composer(Self.composerName(5)))
        #expect(row.title == L("Composers"))
        #expect(row.titlePage == .composers())
        #expect(row.look == .faces)
    }

    @Test func withoutAComposerThereIsNoFirstRow() {
        #expect(LibraryPage.firstComposerRow(in: WorkIndex()) == nil)
        let uncredited = WorkIndex(songs: [Self.song("a", composer: Song.unknownComposer, work: "Work")])
        #expect(LibraryPage.firstComposerRow(in: uncredited) == nil)
    }

    /// The people pass takes the first composers first, then the other composers, then the performers.
    @Test func thePeoplePassStartsWithTheFirstComposers() {
        var songs = (1...12).map {
            Self.song("a\($0)", composer: Self.composerName($0), work: "First", conductor: "Conductor")
        }
        songs.append(Self.song("b12", composer: Self.composerName(12), work: "Second"))
        let people = PersonSweep.people(of: WorkIndex(songs: songs))
        let expected = [12, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11].map { Self.composerName($0) }
        #expect(people.filter { $0.kind == .composer }.map(\.tag) == expected)
        #expect(people.prefix(12).allSatisfy { $0.kind == .composer })
        #expect(people.last == .performer("Conductor"))
    }

    private static func composerName(_ number: Int) -> String { "Composer \(String(format: "%02d", number))" }

    static func song(
        _ id: String, composer: String = "Frédéric Chopin", work: String? = nil, album: String? = nil,
        conductor: String? = nil, created: String? = nil, track: Int = 1, playCount: Int? = nil,
        played: String? = nil
    ) -> Song {
        var song = Song(
            id: id, title: "Track \(id)", album: album ?? "Album \(id)", albumId: "album-\(album ?? id)",
            displayAlbumArtist: conductor, track: track, discNumber: 1, displayComposer: composer,
            contributors: conductor.map {
                [Song.Contributor(role: "conductor", artist: Song.Artist(id: $0, name: $0))]
            },
            works: work.map { [Song.Work(name: $0)] }, playCount: playCount, created: created, played: played)
        song.year = 2000
        return song
    }

    /// Eleven composers, one work and one album each.
    static let songs: [Song] = (1...11).map {
        song(
            "s\($0)", composer: "Composer \(String(format: "%02d", $0))", work: "Work \($0)",
            conductor: "Conductor \($0)", created: "2026-09-\(String(format: "%02d", $0))T10:00:00Z")
    }
    static let index = WorkIndex(songs: songs)

    static func page(
        rows: [LibraryRowSetup] = LibraryRows.standard, favourites: LibraryPage.Favourites = .init(),
        day: Int = 10, index: WorkIndex = LibraryPageTests.index,
        pickDefaults: UserDefaults? = nil
    ) -> LibraryPage {
        var parts = DateComponents(year: 2026, month: 11, day: day, hour: 12)
        parts.calendar = Calendar(identifier: .gregorian)
        return LibraryPage(
            index: index, favourites: favourites, rows: rows, date: parts.date!, calendar: parts.calendar!,
            pickDefaults: pickDefaults)
    }

    private func row(_ kind: LibraryRowKind, id: String = "r", configure: (inout LibraryRowSetup) -> Void = { _ in })
        -> LibraryRowSetup
    {
        var row = LibraryRowSetup(kind: kind, id: id)
        configure(&row)
        return row
    }

    @Test func defaultRowsAreComposersFavouritesLinksAndRecentlyAdded() {
        let index = Self.index
        let favourites = LibraryPage.Favourites(composers: [index.composers[0]])
        let page = Self.page(favourites: favourites)
        #expect(
            page.sections.map(\.title) == [
                nil, L("Composers"), L("Favourites"), nil, L("Recently added"), L("On this iPhone"),
            ])
        #expect(page.sections.first?.pick != nil)
    }

    @Test func rowsWithNothingToShowHide() {
        let page = Self.page()
        #expect(!page.sections.contains { $0.title == L("Favourites") })
        let bare = Self.page(index: WorkIndex(songs: [Self.song("x")]))
        // No track has a date, so Recently added has nothing; the link list still has its tiles.
        #expect(bare.sections.map(\.title) == [nil, L("Composers"), nil, L("On this iPhone")])
        // The link list has tiles, and the empty local music row supplies its hint.
        #expect(Self.page(index: WorkIndex()).sections.map(\.title) == [nil, L("On this iPhone")])
    }

    @Test func composerCardsShowWorkCountAndTheNineLimit() throws {
        let page = Self.page(rows: [row(.composers)])
        let cards = try #require(page.sections.first?.cards)
        #expect(cards.count == 9)
        #expect(Set(cards.map(\.fact)) == [.works(1)])
        guard case .composer(let name) = cards[0].page else {
            Issue.record("not a composer page")
            return
        }
        #expect(name == cards[0].name)
    }

    @Test func factLineIsOneKindForTheWholeRow() throws {
        let performers = Self.page(rows: [row(.performers)])
        #expect(Set(try #require(performers.sections.first?.cards).map(\.fact)) == [.recordings(1)])
        let albums = Self.page(rows: [row(.albums)])
        let card = try #require(albums.sections.first?.cards.first)
        guard case .text(let performer) = card.fact else {
            Issue.record("An album fact must name its performer")
            return
        }
        #expect(performer.hasPrefix("Conductor "))
    }

    @Test func favouritesMixKindsAndNameTheKindInTheFactLine() throws {
        let index = Self.index
        let work = index.composers[2].works[0]
        let favourites = LibraryPage.Favourites(
            composers: [index.composers[0]], albums: [index.albums[1]],
            recordings: [.init(work: work, recording: work.recordings[0])])
        let page = Self.page(rows: [row(.favourites)], favourites: favourites)
        let cards = try #require(page.sections.first?.cards)
        #expect(Set(cards.map(\.fact)) == [.label(L("Composer")), .label(L("Album")), .label(L("Recording"))])
        #expect(page.sections.first?.look == .mixed)
    }

    @Test func aFavouriteUncreditedPartShowsItsAlbumAndCounts() throws {
        let index = WorkIndex(songs: [
            Self.song("c", work: "Nocturnes", album: "Recital", track: 1),
            Self.song("u", composer: "", work: "Lost Piece", album: "Recital", track: 2),
        ])
        let album = try #require(index.albums.first)
        let favourites = LibraryPage.Favourites(uncredited: index.uncreditedParts { $0.songs.map(\.id) == ["u"] })
        let links = row(.links) { $0.links = ["favourites"] }
        let page = Self.page(rows: [row(.favourites), links], favourites: favourites, index: index)
        let cards = try #require(page.sections.first?.cards)
        #expect(cards.map(\.name) == ["Recital"])
        #expect(cards.map(\.fact) == [.label(L("Album"))])
        #expect(cards.first?.page == .album(album.id))
        #expect(page.sections.last?.links.map(\.count) == [1])
        // The card stands for the part, so the composer of another part does not match it.
        let chopin = RecentSearch.terms(of: [.init(terms: [.init(scope: .composers, name: "Frédéric Chopin")])])
        let filtered = row(.favourites) { $0.conditions = chopin }
        #expect(LibraryPage.matchingCount(filtered, index: index, favourites: favourites) == 0)
    }

    @Test func theRecordingsOfAnUncreditedPartKeepOneOrder() {
        let index = WorkIndex(
            songs: (1...8).map {
                Self.song("u\($0)", composer: "", work: "Lost Piece \($0)", album: "Recital", track: $0)
            })
        let parts = index.uncreditedParts { _ in true }
        let ids = parts.flatMap(\.recordings).map(\.id)
        #expect(parts.count == 1)
        #expect(ids.count == 8)
        #expect(ids == ids.sorted())
    }

    @Test func randomOrderHoldsForADayAndChangesWithTheDate() throws {
        let names = { (page: LibraryPage) in try #require(page.sections.first?.cards).map(\.name) }
        let today = Self.page(rows: [row(.composers)])
        let again = Self.page(rows: [row(.composers)])
        #expect(try names(today) == names(again))
        let other = (11...14).map { Self.page(rows: [row(.composers)], day: $0) }
        #expect(try other.contains { try names($0) != names(today) })
        let second = Self.page(rows: [row(.composers, id: "other")])
        #expect(try names(second) != names(today))
    }

    @Test func aRowTitleHandsItsConditionsSortAndTodayToThePage() throws {
        let term = RecentSearch.Term(kind: .composer, name: "Composer 03")
        let random = Self.page(rows: [row(.composers) { $0.conditions = [[term]] }])
        let section = try #require(random.sections.first)
        #expect(
            section.titlePage
                == .composers(
                    ListPageStart(
                        conditions: [.init(terms: [term.searchTerm])], today: section.cards.map(\.name))))
        let az = try #require(Self.page(rows: [row(.composers) { $0.sort = .az }]).sections.first)
        #expect(az.titlePage == .composers(ListPageStart(sort: .az)))
        let best = try #require(Self.page(rows: [row(.composers) { $0.sort = .best }]).sections.first)
        #expect(best.titlePage == .composers(ListPageStart(sort: .best)))
        let tiles = Self.page(rows: [row(.links) { $0.links = ["composers"] }])
        #expect(try #require(tiles.sections.first?.links.first).page == .composers())
    }

    @Test func aRowTitleOpensItsPageInTheRowsPageFormWhileATileOpensTheStandardForm() throws {
        let grid = try #require(Self.page(rows: [row(.composers) { ($0.sort, $0.page) = (.az, .grid) }]).sections.first)
        #expect(grid.titlePage == .composers(ListPageStart(sort: .az, form: .grid)))
        guard case .composers(let start)? = grid.titlePage else { return }
        #expect(ListPageVisit(kind: .composers, start: start).form == .grid)
        let compact = try #require(
            Self.page(rows: [row(.composers, id: "other") { ($0.sort, $0.page) = (.az, .compact) }]).sections.first)
        #expect(compact.titlePage == .composers(ListPageStart(sort: .az, form: .compact)))
        let added = try #require(Self.page(rows: [row(.added) { $0.page = .rich }]).sections.first)
        #expect(added.titlePage == .albums(ListPageStart(form: .rich)))
        let tiles = Self.page(rows: [row(.links) { $0.links = ["composers", "albums"] }])
        #expect(try #require(tiles.sections.first?.links).map(\.page) == [.composers(), .albums()])
        #expect(ListPageVisit(kind: .composers, start: ListPageStart()).form == .rich)
    }

    @Test func aPageFormThatThePageDoesNotOfferOpensTheStandardForm() {
        #expect(ListPageVisit(kind: .albums, start: ListPageStart(form: .compact)).form == .grid)
        #expect(ListPageVisit(kind: .favourites, start: ListPageStart(form: .grid)).form == .grouped)
    }

    @Test(arguments: [LibraryRowKind.composers, .performers])
    func aRandomPeopleRowHandsTodaysPeopleForTheDayAndNewOnesLater(kind: LibraryRowKind) throws {
        func today(day: Int) throws -> [String] {
            let section = try #require(Self.page(rows: [row(kind)], day: day).sections.first)
            let start: ListPageStart
            switch section.titlePage {
            case .composers(let given)?: start = given
            case .performers(let given)?: start = given
            default:
                Issue.record("The row title opens no people page")
                return []
            }
            #expect(start.today == section.cards.map(\.name))
            #expect(start.today.count == 9)
            return start.today
        }
        let first = try today(day: 10)
        #expect(try today(day: 10) == first)
        #expect(try (11...14).map { try today(day: $0) }.contains { $0 != first })
    }

    @Test func aPerformersRowTitleOpensPerformersInTheSortOfTheRow() throws {
        let az = try #require(Self.page(rows: [row(.performers) { $0.sort = .az }]).sections.first)
        #expect(az.titlePage == .performers(ListPageStart(sort: .az)))
    }

    @Test func recentlyAddedListsAlbumsNewestFirstAndSkipsUndated() throws {
        var songs = Self.songs
        songs.append(Self.song("undated", composer: "Composer 99"))
        let page = Self.page(rows: [row(.added)], index: WorkIndex(songs: songs))
        let cards = try #require(page.sections.first?.cards)
        #expect(cards.count == 9)
        #expect(cards.first?.name == "Album s11")
        #expect(!cards.contains { $0.name == "Album undated" })
    }

    @Test func recentlyAddedOpensAlbumsNewestAddedFirst() throws {
        var songs = Self.songs
        songs.append(Self.song("undated", composer: "Composer 99"))
        let index = WorkIndex(songs: songs)
        let section = try #require(Self.page(rows: [row(.added)], index: index).sections.first)
        #expect(section.titlePage == .albums())
        guard case .albums(let start)? = section.titlePage else { return }
        let page = ListPage(
            index: index, listener: .init(), visit: ListPageVisit(kind: .albums, start: start), date: .now)
        #expect(page.title == L("Albums"))
        let names = page.sections.flatMap(\.lines).map(\.name)
        #expect(Array(names.prefix(3)) == ["Album s11", "Album s10", "Album s9"])
        #expect(names.last == "Album undated")
        #expect(names.count == 12)
        #expect(page.sentence.hasSuffix("; sorted by date added"))
    }

    @Test func anAlbumsRowTitleHandsItsSortWhereTheAlbumsPageOffersIt() throws {
        let az = try #require(Self.page(rows: [row(.albums) { $0.sort = .az }]).sections.first)
        #expect(az.titlePage == .albums(ListPageStart(sort: .az)))
        let newest = try #require(Self.page(rows: [row(.albums)]).sections.first)
        #expect(newest.titlePage == .albums())
        let random = try #require(Self.page(rows: [row(.albums) { $0.sort = .random }]).sections.first)
        #expect(random.titlePage == .albums())
    }

    /// Recording `n` of the heard fixtures was played on 2026-10-`n`; the others have no play.
    private static func heardIndex(_ days: [Int], unheard: Int = 2) -> WorkIndex {
        let heard = days.map {
            song(
                "h\($0)", composer: "Heard \($0)", work: "Heard work \($0)", conductor: "Lead \($0)",
                playCount: 1, played: "2026-10-\(String(format: "%02d", $0))T08:00:00.123456789Z")
        }
        let never = (0..<unheard).map { song("n\($0)", composer: "Never \($0)", work: "Never work \($0)") }
        return WorkIndex(songs: heard + never)
    }

    @Test func recentlyHeardListsRecordingsByLastHeardNewestFirst() throws {
        let page = Self.page(rows: [row(.heard)], index: Self.heardIndex([3, 12, 7]))
        let cards = try #require(page.sections.first?.cards)
        #expect(cards.map(\.fact) == [.text("Lead 12"), .text("Lead 7"), .text("Lead 3")])
        #expect(cards.map(\.name) == ["Heard work 12", "Heard work 7", "Heard work 3"])
        #expect(page.sections.first?.title == L("Recently heard"))
    }

    @Test func recentlyHeardMovesAfterALocalPlay() throws {
        var index = Self.heardIndex([3, 7])
        let item = try #require(index.listRecordings.first { $0.recording.songs.first?.id == "n0" })
        var song = try #require(item.recording.songs.first)
        song.playCount = 1
        song.played = "2027-01-02T12:00:00Z"
        index.updatePlay(song)
        let page = Self.page(rows: [row(.heard)], index: index)
        let cards = try #require(page.sections.first?.cards)
        #expect(cards.map(\.name) == ["Never work 0", "Heard work 7", "Heard work 3"])
    }

    @Test func recentlyHeardKeepsOnlyTheNewestCards() throws {
        let index = Self.heardIndex(Array(1...20))
        let page = Self.page(rows: [row(.heard)], index: index)
        let cards = try #require(page.sections.first?.cards)
        #expect(cards.count == 9)
        #expect(cards.map(\.name) == (12...20).reversed().map { "Heard work \($0)" })
    }

    @Test func recentlyHeardKeepsComposerlessTracksOnTheirAlbum() throws {
        let song = Self.song(
            "u", composer: "", work: "Lost Piece", album: "Mystery", playCount: 1,
            played: "2026-10-12T08:00:00Z")
        let page = Self.page(rows: [row(.heard)], index: WorkIndex(songs: [song]))
        let card = try #require(page.sections.first?.cards.first)
        #expect(card.name == "Mystery")
        #expect(card.page == .album("album-Mystery"))
    }

    @Test func recentlyHeardOpensRecordingsLastHeardFirst() throws {
        let index = Self.heardIndex([3, 12, 7])
        let section = try #require(Self.page(rows: [row(.heard)], index: index).sections.first)
        #expect(section.titlePage == .recordings(ListPageStart(sort: .heard)))
        guard case .recordings(let start)? = section.titlePage else { return }
        let page = ListPage(
            index: index, listener: .init(), visit: ListPageVisit(kind: .recordings, start: start), date: .now)
        #expect(page.title == L("Recordings"))
        // The page lists every recording: the heard ones first, then those never heard, A to Z.
        #expect(
            page.sections.flatMap(\.lines).map(\.name) == [
                "Heard work 12", "Heard work 7", "Heard work 3", "Never work 0", "Never work 1",
            ])
        #expect(page.sentence.hasSuffix("; sorted by last heard"))
    }

    @Test func aRecordingsRowTitleOpensRecordingsWithItsSortWhereThePageOffersIt() throws {
        let random = try #require(Self.page(rows: [row(.recordings)]).sections.first)
        #expect(random.titlePage == .recordings())
        let az = try #require(Self.page(rows: [row(.recordings) { $0.sort = .az }]).sections.first)
        #expect(az.titlePage == .recordings(ListPageStart(sort: .az)))
        let newest = try #require(Self.page(rows: [row(.recordings) { $0.sort = .newest }]).sections.first)
        #expect(newest.titlePage == .recordings())
    }

    @Test func noLinkTileOpensRecordings() throws {
        let list = row(.links) { $0.links = LibraryRowSetup.defaultLinks + ["recordings"] }
        let page = Self.page(rows: [list])
        let links = try #require(page.sections.first?.links)
        #expect(!links.contains { if case .recordings = $0.page { true } else { false } })
    }

    @Test func recentlyHeardLeavesOutRecordingsNeverHeard() throws {
        let page = Self.page(rows: [row(.heard)], index: Self.heardIndex([5]))
        #expect(try #require(page.sections.first?.cards).count == 1)
    }

    @Test(arguments: [LibrarySort.random, .az])
    func recentlyHeardAlternativeSortsExcludeUnheardRecordings(sort: LibrarySort) throws {
        let page = Self.page(rows: [row(.heard) { $0.sort = sort }], index: Self.heardIndex([3, 7]))
        let cards = try #require(page.sections.first?.cards)
        #expect(Set(cards.map(\.name)) == ["Heard work 3", "Heard work 7"])
        if sort == .az { #expect(cards.map(\.name) == ["Heard work 3", "Heard work 7"]) }
    }

    @Test(arguments: [LibrarySort.random, .az])
    func recentlyHeardAlternativeSortsHideWhenNothingIsHeard(sort: LibrarySort) {
        let page = Self.page(rows: [row(.heard) { $0.sort = sort }], index: Self.heardIndex([]))
        #expect(page.sections.isEmpty)
    }

    @Test func recentlyHeardLeavesOutARecordingWithTooFewMovementsHeard() {
        // One of three movements heard is not "heard".
        let songs = (1...3).map {
            Self.song(
                "m\($0)", composer: "Composer", work: "Symphony", album: "Album", track: $0,
                playCount: $0 == 1 ? 1 : nil, played: $0 == 1 ? "2026-10-01T08:00:00Z" : nil)
        }
        let page = Self.page(rows: [row(.heard)], index: WorkIndex(songs: songs))
        #expect(page.sections.isEmpty)
    }

    @Test func recentlyHeardHidesWhenNothingIsHeard() {
        #expect(Self.page(rows: [row(.heard)]).sections.isEmpty)
        #expect(Self.page(rows: [row(.heard)], index: Self.heardIndex([])).sections.isEmpty)
    }

    @Test func recentlyHeardKeepsAHeardRecordingWithoutADateAfterTheDatedOnes() throws {
        var songs = Self.heardIndex([4]).composers.flatMap(\.works).flatMap(\.recordings).flatMap(\.songs)
        songs.append(Self.song("u", composer: "Undated", work: "Undated work", conductor: "Lead U", playCount: 2))
        let page = Self.page(rows: [row(.heard)], index: WorkIndex(songs: songs))
        #expect(try #require(page.sections.first?.cards).map(\.fact) == [.text("Lead 4"), .text("Lead U")])
    }

    /// One album of `works` one-track works; work `n` was played on day `2n` of 2026-10 when `heard` holds `n`.
    private static func albumSongs(works: Int, heard: Set<Int>) -> [Song] {
        (1...works).map {
            song(
                "a\($0)", composer: "Album composer", work: "Album work \($0)", album: "Recital",
                conductor: "Album lead", track: $0, playCount: heard.contains($0) ? 1 : nil,
                played: heard.contains($0) ? "2026-10-\(String(format: "%02d", $0 * 2))T08:00:00Z" : nil)
        }
    }

    @Test func recentlyHeardShowsAMostlyHeardAlbumAsOneAlbumCard() throws {
        let songs = Self.albumSongs(works: 3, heard: [1, 3])
        let others = Self.heardIndex([5, 7]).composers.flatMap(\.works).flatMap(\.recordings).flatMap(\.songs)
        let index = WorkIndex(songs: songs + others)
        let album = try #require(index.albums.first { $0.title == "Recital" })
        let page = Self.page(rows: [row(.heard)], index: index)
        let cards = try #require(page.sections.first?.cards)
        // The album was last heard on day 6, between the recordings of days 7 and 5.
        #expect(cards.map(\.name) == ["Heard work 7", "Recital", "Heard work 5"])
        #expect(cards[1].page == .album(album.id))
        #expect(cards[1].fact == .text("Album lead"))
        #expect(LibraryPage.matchingCount(row(.heard), index: index, favourites: .init()) == 3)
    }

    @Test(arguments: [(3, Set([2])), (2, Set([1])), (4, Set([1, 4]))])
    func recentlyHeardShowsTheHeardRecordingsOfAnAlbumHeardHalfOrLess(works: Int, heard: Set<Int>) throws {
        let page = Self.page(rows: [row(.heard)], index: WorkIndex(songs: Self.albumSongs(works: works, heard: heard)))
        let cards = try #require(page.sections.first?.cards)
        #expect(Set(cards.map(\.name)) == Set(heard.map { "Album work \($0)" }))
        #expect(!cards.contains { if case .album = $0.page { true } else { false } })
    }

    /// A heard part without a composer has no recording page, so its album stands in for it. The heard recordings with
    /// a composer keep their own cards while the album is heard half or less.
    @Test(arguments: [
        (Set<Int>(), ["Recital"]), (Set([1]), ["Recital", "Album work 1"]),
        (Set([1, 2]), ["Recital"]),
    ])
    func recentlyHeardShowsTheAlbumOfAHeardUncreditedPart(credited: Set<Int>, names: [String]) throws {
        let part = Self.song(
            "u", composer: "", work: "Lost Piece", album: "Recital", conductor: "Album lead", track: 9, playCount: 1,
            played: "2026-10-20T08:00:00Z")
        let index = WorkIndex(songs: Self.albumSongs(works: 3, heard: credited) + [part])
        let album = try #require(index.albums.first)
        let cards = try #require(Self.page(rows: [row(.heard)], index: index).sections.first?.cards)
        #expect(cards.map(\.name) == names)
        #expect(cards.first?.page == .album(album.id))
    }

    @Test func recentlyHeardLeavesOutTheAlbumOfAnUnheardUncreditedPart() throws {
        let part = Self.song("u", composer: "", work: "Lost Piece", album: "Recital", conductor: "Album lead", track: 9)
        let index = WorkIndex(songs: Self.albumSongs(works: 3, heard: [1]) + [part])
        let cards = try #require(Self.page(rows: [row(.heard)], index: index).sections.first?.cards)
        #expect(cards.map(\.name) == ["Album work 1"])
    }

    @Test func recentlyHeardFollowsTheCountAndPrecedesLocalMusic() throws {
        let page = Self.page(rows: [row(.heard) { $0.count = 6 }], index: Self.heardIndex(Array(1...9)))
        #expect(try #require(page.sections.first?.cards).count == 6)
        #expect(LibraryRows.standard.dropLast().last?.kind == .heard)
        let index = Self.heardIndex([2])
        let all = Self.page(rows: LibraryRows.standard, index: index)
        #expect(all.sections.dropLast().last?.title == L("Recently heard"))
    }

    @Test func titleIsOneWholeStringPerKindAndSort() {
        let plain = Self.page(rows: [row(.albums)])
        #expect(plain.sections.first?.title == L("Albums"))
        let az = Self.page(rows: [row(.albums) { $0.sort = .az }])
        #expect(az.sections.first?.title == L("Albums A to Z"))
        let composersAZ = Self.page(rows: [row(.composers) { $0.sort = .az }])
        #expect(composersAZ.sections.first?.title == L("Composers A to Z"))
    }

    @Test func aNewLinkListShowsPerformersAlbumsGenresAndRoles() throws {
        let links = try #require(Self.page(rows: [row(.links)]).sections.first?.links)
        #expect(links.map(\.title) == [L("Performers"), L("Albums"), L("Genres"), L("Roles")])
        #expect(links[0].count == Self.index.performers.count)
        #expect(links[1].count == Self.index.albums.count)
        // Composers, Conductors and Performers: every conductor is a performer.
        #expect(links[3].count == 3)
        let rows = Set(LibraryRows.standard.map(\.kind.rawValue))
        #expect(rows.isDisjoint(with: links.map(\.id)), "A default link repeats a default row")
    }

    @Test func aTileOpensItsWholePageInStandardSettings() throws {
        // A start without conditions, sort, form and Today items, so the page takes its own standards.
        let expected: [(id: String, page: Page)] = [
            ("composers", .composers()), ("performers", .performers()), ("albums", .albums()),
            ("favourites", .favourites()), ("genres", .genres), ("roles", .roles()),
        ]
        for tile in expected {
            let page = Self.page(rows: [row(.links) { $0.links = [tile.id] }])
            #expect(try #require(page.sections.first?.links).map(\.page) == [tile.page], "\(tile.id)")
        }
    }

    @Test func thePageStandardsAreFixed() {
        let expected: [(ListPageKind, ListPageSort)] = [
            (.composers, .az), (.performers, .az), (.albums, .newest), (.favourites, .az), (.genres, .az),
            (.roles, .az),
        ]
        for (kind, sort) in expected {
            let visit = ListPageVisit(kind: kind, start: ListPageStart())
            #expect(visit.sort == sort)
            #expect(visit.conditions.isEmpty && visit.today.isEmpty && visit.findText.isEmpty)
        }
    }

    @Test(arguments: ["works", "playlists"])
    func aStoredLinkWithoutAPageGivesNoTile(id: String) throws {
        let list = row(.links) { $0.links = [id, "performers"] }
        #expect(try #require(Self.page(rows: [list]).sections.first?.links).map(\.id) == ["performers"])
        #expect(Self.page(rows: [row(.links) { $0.links = [id] }]).sections.isEmpty)
    }

    @Test func aSecondLinkListRepeatsTilesAndRows() {
        let rows = [
            row(.composers, id: "faces"), row(.links, id: "first"),
            row(.links, id: "second") { $0.links = ["composers", "albums"] },
        ]
        let page = Self.page(rows: rows)
        #expect(page.sections.map(\.id) == ["faces", "first", "second"])
        #expect(page.sections[1].links.map(\.id) == ["performers", "albums", "genres", "roles"])
        #expect(page.sections[2].links.map(\.id) == ["composers", "albums"])
    }

    @Test func countCutsTheRowAndTilesUseTheirOwnCounts() throws {
        let six = Self.page(rows: [row(.albums) { $0.count = 6 }])
        #expect(six.sections.first?.cards.count == 6)
        let tiles = Self.page(rows: [row(.albums) { ($0.form, $0.count) = (.tiles, 3) }])
        #expect(tiles.sections.first?.cards.count == 3)
        #expect(tiles.sections.first?.isTiles == true)
    }

    @Test func kindsWithoutDrawingYetStayHidden() {
        let page = Self.page(rows: [row(.saved)])
        #expect(page.sections.isEmpty)
    }

    /// Each row kind in its start settings, and the page that its title opens. Today is the row's own cards.
    @Test func everyRowTitleOpensThePageOfItsKind() throws {
        let index = Self.heardIndex([3, 7], unheard: 9)
        let favourites = LibraryPage.Favourites(composers: [index.composers[0]])
        let added = Self.songs
        func section(_ kind: LibraryRowKind) throws -> LibraryPage.Section {
            let source = kind == .added ? WorkIndex(songs: added) : index
            return try #require(
                Self.page(rows: [row(kind)], favourites: favourites, index: source).sections.first)
        }
        let composers = try section(.composers)
        let performers = try section(.performers)
        let table: [(LibraryRowKind, Page?)] = [
            (.composers, .composers(ListPageStart(today: composers.cards.map(\.name)))),
            (.performers, .performers(ListPageStart(today: performers.cards.map(\.name)))),
            (.favourites, .favourites()),
            (.albums, .albums()),
            (.added, .albums()),
            (.recordings, .recordings()),
            (.heard, .recordings(ListPageStart(sort: .heard))),
            (.pick, nil),
            (.links, nil),
        ]
        for (kind, page) in table {
            #expect(try section(kind).titlePage == page, "\(kind)")
        }
    }

    @Test(arguments: [LibraryRowKind.albums, .added, .recordings, .heard, .favourites, .iphone])
    func randomNonPeopleRowsOpenInThePageSort(kind: LibraryRowKind) throws {
        let index = Self.heardIndex([3, 7])
        let source = kind == .albums || kind == .added ? Self.index : index
        let favourites = LibraryPage.Favourites(composers: source.composers)
        let section = try #require(
            Self.page(rows: [row(kind) { $0.sort = .random }], favourites: favourites, index: source).sections.first)
        let expected: Page =
            switch kind {
            case .albums, .added: .albums()
            case .recordings, .heard: .recordings()
            case .iphone: .recordings(ListPageStart(conditions: [.init(terms: [.onThisIPhone])]))
            default: .favourites()
            }
        #expect(section.titlePage == expected)
    }

    @Test func aFavouritesRowTitleHandsItsConditionsAndSortButNoToday() throws {
        let index = Self.index
        let favourites = LibraryPage.Favourites(composers: Array(index.composers.prefix(3)))
        let term = RecentSearch.Term(kind: .composer, name: "Composer 02")
        let az = try #require(
            Self.page(rows: [row(.favourites) { ($0.sort, $0.conditions) = (.az, [[term]]) }], favourites: favourites)
                .sections.first)
        #expect(az.titlePage == .favourites(ListPageStart(conditions: [.init(terms: [term.searchTerm])], sort: .az)))
        let random = try #require(Self.page(rows: [row(.favourites)], favourites: favourites).sections.first)
        #expect(random.titlePage == .favourites())
    }

    @Test func aRandomPeopleRowOpensItsPageWithTodayThenTheOthersAToZ() throws {
        let term = RecentSearch.Term(kind: .composer, name: "Composer 03")
        let section = try #require(Self.page(rows: [row(.composers) { $0.count = 6 }]).sections.first)
        guard case .composers(let start)? = section.titlePage else {
            Issue.record("The row title opens no Composers page")
            return
        }
        #expect(start.sort == nil)
        let page = ListPage(
            index: Self.index, listener: .init(), visit: ListPageVisit(kind: .composers, start: start), date: .now)
        #expect(page.sections.map(\.id) == [.today, .all])
        #expect(page.sections[0].lines.map(\.name) == section.cards.map(\.name))
        let rest = page.sections[1].lines.map(\.name)
        #expect(rest.count == 5)
        #expect(rest == rest.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        // A filtered random row keeps its conditions and hands only the people it shows.
        let filtered = try #require(
            Self.page(rows: [row(.composers) { $0.conditions = [[term]] }]).sections.first)
        #expect(filtered.cards.map(\.name) == ["Composer 03"])
        #expect(
            filtered.titlePage
                == .composers(ListPageStart(conditions: [.init(terms: [term.searchTerm])], today: ["Composer 03"])))
    }

    @Test func aVisitChangesNothingThatTheRowHandsOver() throws {
        let term = RecentSearch.Term(kind: .composer, name: "Composer 03")
        let rows = [row(.composers) { ($0.sort, $0.conditions) = (.best, [[term]]) }]
        let before = try #require(Self.page(rows: rows).sections.first?.titlePage)
        guard case .composers(let start) = before else {
            Issue.record("The row title opens no Composers page")
            return
        }
        var visit = ListPageVisit(kind: .composers, start: start)
        visit.sort = .heard
        visit.form = .grid
        visit.findText = "Composer"
        visit.showAll()
        #expect(visit.conditions.isEmpty)
        #expect(rows[0].page == nil)
        #expect(rows[0].sort == .best)
        #expect(rows[0].conditions == [[term]])
        #expect(try #require(Self.page(rows: rows).sections.first?.titlePage) == before)
        #expect(ListPageVisit(kind: .composers, start: start).sort == .best)
    }

    @Test func theDailyPickHasNoTitleLinkAndOpensNoWork() throws {
        let section = try #require(Self.page(rows: [row(.pick)]).sections.first)
        #expect(section.title == nil)
        #expect(section.titlePage == nil)
        let pick = try #require(section.pick)
        if case .work = pick.page { Issue.record("The Daily pick opens a work") }
        #expect(!pick.sentence.contains { if case .name(_, .work) = $0 { true } else { false } })
    }

    /// A Works row from an older build falls away like a kind that this build does not know.
    @Test func aWorksRowShowsNothing() {
        #expect(Self.page(rows: [row(.works)]).sections.isEmpty)
    }
}
