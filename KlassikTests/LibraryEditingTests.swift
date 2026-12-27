import Foundation
import Testing

@testable import Klassik

@MainActor
struct LibraryEditingTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func rows() throws -> LibraryRows {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = DeviceStore(server: URL(string: "https://music.example.org")!, username: "listener", folder: root)
        return LibraryRows(file: ListenerFile(store: store), defaults: defaults)
    }

    private func kinds(_ rows: LibraryRows) -> [LibraryRowKind] { rows.rows.map(\.kind) }

    // MARK: Choices

    @Test func sourceOfAKindRowChangesTheKind() {
        var row = LibraryRowSetup(kind: .composers)
        #expect(row.choices(for: .source).map(\.id) == ["composers", "performers", "recordings", "albums"])
        row.choose("albums", for: .source)
        #expect(row.kind == .albums)
        #expect(row.source == .albums)
    }

    @Test func aRowThatFixesItsSourceOffersOnlyThatSource() {
        #expect(LibraryRowSetup(kind: .favourites).choices(for: .source).map(\.title) == ["Favourites"])
        #expect(LibraryRowSetup(kind: .added).choices(for: .source).map(\.title) == ["Albums"])
        #expect(LibraryRowSetup(kind: .heard).choices(for: .source).map(\.title) == ["Recordings"])
        #expect(LibraryRowSetup(kind: .pick).choices(for: .source).map(\.title) == ["Whole library"])
    }

    /// Stored rows without a field read these values, so they must not move.
    @Test func aNewRowStartsWithTheSettingsOfItsKind() {
        let table: [(LibraryRowKind, LibrarySource, LibrarySort, LibraryForm)] = [
            (.pick, .library, .random, .covers), (.composers, .composers, .random, .faces),
            (.performers, .performers, .random, .faces), (.works, .works, .random, .covers),
            (.recordings, .recordings, .random, .covers), (.albums, .albums, .newest, .covers),
            (.favourites, .library, .random, .covers), (.added, .library, .newest, .covers),
            (.heard, .library, .heard, .covers), (.saved, .library, .random, .covers),
            (.links, .library, .random, .tiles), (.iphone, .library, .newest, .covers),
        ]
        #expect(table.map(\.0) == LibraryRowKind.allCases)
        for (kind, source, sort, form) in table {
            let row = LibraryRowSetup(kind: kind)
            #expect(row.source == source && row.sort == sort && row.form == form, "\(kind)")
            #expect(row.count == 9)
        }
    }

    @Test func addRowOffersEveryKindThatTheTabDrawsInOrder() {
        #expect(
            LibraryRowSetup.addable == [
                .pick, .composers, .performers, .recordings, .albums, .favourites, .added, .heard, .links, .iphone,
            ])
    }

    @Test func formsOnlyFitTheSource() {
        #expect(LibraryRowSetup(kind: .composers).choices(for: .form).map(\.id) == ["faces"])
        #expect(LibraryRowSetup(kind: .performers).choices(for: .form).map(\.id) == ["faces"])
        #expect(LibraryRowSetup(kind: .favourites).choices(for: .form).map(\.id) == ["covers"])
        #expect(LibraryRowSetup(kind: .albums).choices(for: .form).map(\.id) == ["covers", "tiles"])
    }

    @Test func countsFollowTheForm() {
        var row = LibraryRowSetup(kind: .albums)
        #expect(row.choices(for: .count).map(\.id) == ["6", "9", "12"])
        row.choose("tiles", for: .form)
        #expect(row.choices(for: .count).map(\.id) == ["3", "6", "9"])
    }

    @Test func aFormChangeKeepsTheCountThatFitsAndResetsOneThatDoesNot() {
        var row = LibraryRowSetup(kind: .albums)
        row.choose("6", for: .count)
        row.choose("tiles", for: .form)
        #expect(row.count == 6)
        row.choose("3", for: .count)
        row.choose("covers", for: .form)
        #expect(row.count == 9)
    }

    @Test func aSourceChangeFitsFormAndSort() {
        var row = LibraryRowSetup(kind: .albums)
        row.choose("tiles", for: .form)
        row.choose("newest", for: .sort)
        row.choose("composers", for: .source)
        #expect(row.form == .faces)
        #expect(row.sort == .random)
        row.choose("albums", for: .source)
        #expect(row.form == .covers)
    }

    @Test func aChoiceOutsideTheOffersChangesNothing() {
        var row = LibraryRowSetup(kind: .composers)
        row.choose("tiles", for: .form)
        row.choose("newest", for: .sort)
        row.choose("7", for: .count)
        row.choose("favourites", for: .source)
        row.choose("works", for: .source)
        #expect(row == LibraryRowSetup(kind: .composers, id: row.id))
    }

    // MARK: Page

    @Test func aRowOffersTheFormsOfThePageThatItsTitleOpens() {
        func page(_ kind: LibraryRowKind) -> [String] { LibraryRowSetup(kind: kind).choices(for: .page).map(\.id) }
        #expect(page(.composers) == ["rich", "compact", "grid"])
        #expect(page(.performers) == ["rich", "compact", "grid"])
        #expect(page(.albums) == ["grid", "rich"])
        #expect(page(.added) == ["grid", "rich"])
        #expect(page(.recordings) == ["rich", "grid"])
        #expect(page(.heard) == ["rich", "grid"])
        #expect(LibraryRowSetup(kind: .composers).choices(for: .page).first(where: \.isCurrent)?.title == "Rich list")
        #expect(LibraryRowSetup(kind: .albums).choices(for: .page).first(where: \.isCurrent)?.title == "Grid")
    }

    @Test func pageIsTheLastSettingAndOnlyWhereThePageHasAChoice() {
        #expect(LibraryRowSetup(kind: .composers).fields == [.source, .filter, .sort, .form, .count, .page])
        #expect(LibraryRowSetup(kind: .heard).fields.last == .page)
        #expect(!LibraryRowSetup(kind: .favourites).fields.contains(.page))
        #expect(LibraryRowSetup(kind: .pick).fields == [.source])
        #expect(LibraryRowSetup(kind: .links).fields.isEmpty)
    }

    @Test func theChosenPageFormStaysWithTheRow() {
        var row = LibraryRowSetup(kind: .composers)
        row.choose("grid", for: .page)
        #expect(row.page == .grid)
        row.choose("6", for: .count)
        row.choose("az", for: .sort)
        #expect(row.page == .grid)
        row.choose("grouped", for: .page)
        #expect(row.page == .grid)
    }

    @Test func theSameSourceKeepsThePageFormAndAnotherSourceStartsFromItsStandard() {
        var row = LibraryRowSetup(kind: .composers)
        row.choose("compact", for: .page)
        row.choose("composers", for: .source)
        #expect(row.page == .compact)
        row.choose("performers", for: .source)
        #expect(row.page == nil)
        #expect(row.choices(for: .page).first(where: \.isCurrent)?.id == "rich")
        row.choose("compact", for: .page)
        row.choose("albums", for: .source)
        #expect(row.page == nil)
        #expect(row.choices(for: .page).first(where: \.isCurrent)?.id == "grid")
    }

    @Test func peopleOfferBestKnownWhileUnbuiltSortsStayHidden() {
        let sorts = LibraryRowSetup(kind: .composers).choices(for: .sort).map(\.id)
        #expect(sorts == ["random", "best", "az"])
        #expect(!LibraryRowSetup(kind: .albums).choices(for: .sort).map(\.id).contains("heard"))
        #expect(LibraryRowSetup(kind: .heard).choices(for: .sort).map(\.id).contains("heard"))
    }

    @Test func theCurrentChoiceIsMarked() {
        var row = LibraryRowSetup(kind: .albums)
        row.choose("12", for: .count)
        #expect(row.choices(for: .count).filter(\.isCurrent).map(\.id) == ["12"])
    }

    @Test func aDailyPickAndALinkListHaveOnlyTheSettingsThatExist() {
        #expect(LibraryRowSetup(kind: .pick).fields == [.source])
        #expect(LibraryRowSetup(kind: .links).fields.isEmpty)
        #expect(LibraryRowSetup(kind: .albums).fields == [.source, .filter, .sort, .form, .count, .page])
    }

    // MARK: Links

    @Test func aNewLinkListOffersEveryLinkWithTheCheckedOnesFirst() {
        let row = LibraryRowSetup(kind: .links)
        #expect(row.offeredLinks == [.performers, .albums, .genres, .roles, .composers, .favourites])
        #expect(row.offeredLinks.filter(row.isChecked) == [.performers, .albums, .genres, .roles])
        #expect(row.linkOrder == nil)
    }

    @Test func anUncheckedLinkKeepsItsPlace() {
        var row = LibraryRowSetup(kind: .links)
        let before = row.offeredLinks
        row.toggle(.albums)
        #expect(row.links == ["performers", "genres", "roles"])
        #expect(row.offeredLinks == before)
        row.toggle(.albums)
        #expect(row.links == ["performers", "albums", "genres", "roles"])
    }

    @Test func aMoveReordersTheTilesAndACheckedLinkTakesItsPlace() {
        var row = LibraryRowSetup(kind: .links)
        // Roles to the top, then Favourites below it while it is unchecked.
        row.moveLinks(fromOffsets: [3], toOffset: 0)
        row.moveLinks(fromOffsets: [5], toOffset: 1)
        #expect(row.offeredLinks == [.roles, .favourites, .performers, .albums, .genres, .composers])
        #expect(row.links == ["roles", "performers", "albums", "genres"])
        row.toggle(.favourites)
        #expect(row.links == ["roles", "favourites", "performers", "albums", "genres"])
    }

    @Test func everyLinkCanBeUnchecked() {
        var row = LibraryRowSetup(kind: .links)
        for link in LibraryLink.allCases where row.isChecked(link) { row.toggle(link) }
        #expect(row.links.isEmpty)
        #expect(row.subtitle == "No links")
        #expect(LibraryPageTests.page(rows: [row]).sections.isEmpty)
        #expect(row.offeredLinks.count == LibraryLink.allCases.count)
    }

    /// The setup of an older build names links that this build does not draw. An edit leaves them in their places.
    @Test func anEditKeepsTheStoredLinksThatAreNotOffered() {
        var row = LibraryRowSetup(kind: .links)
        row.links = ["performers", "works", "albums", "genres", "roles", "playlists"]
        #expect(row.offeredLinks == [.performers, .albums, .genres, .roles, .composers, .favourites])
        row.toggle(.genres)
        #expect(row.links == ["performers", "works", "albums", "roles", "playlists"])
        row.moveLinks(fromOffsets: [0], toOffset: 2)
        #expect(row.links == ["albums", "works", "performers", "roles", "playlists"])
    }

    /// Another program can write the links alone. The tab draws `links`, so the settings follow them.
    @Test func anOrderThatContradictsTheLinksDoesNotCount() {
        var row = LibraryRowSetup(kind: .links)
        row.linkOrder = ["albums", "performers", "albums"]
        row.links = ["roles", "albums"]
        #expect(row.offeredLinks == [.roles, .albums, .composers, .performers, .genres, .favourites])
    }

    @Test func theTabDrawsEveryOfferedLink() throws {
        var row = LibraryRowSetup(kind: .links)
        row.links = LibraryLink.allCases.map(\.rawValue)
        let tiles = try #require(LibraryPageTests.page(rows: [row]).sections.first?.links)
        #expect(tiles.map(\.title) == LibraryLink.allCases.map(\.title))
        #expect(tiles.map(\.page) == LibraryLink.allCases.map { $0.listPage.page() })
    }

    @Test func theEditorChangesTheLinksOfTheStoredRow() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = try rows()
        let editor = LibraryEditor(rows: rows)
        let index = try #require(rows.rows.firstIndex { $0.kind == .links })
        let id = rows.rows[index].id
        editor.toggle(.composers, ofRow: id)
        #expect(rows.rows[index].links == ["performers", "albums", "genres", "roles", "composers"])
        editor.moveLinks(fromOffsets: [4], toOffset: 0, ofRow: id)
        #expect(rows.rows[index].links == ["composers", "performers", "albums", "genres", "roles"])
    }

    // MARK: Subtitle

    @Test func subtitleSaysWhatTheRowShowsWithCommas() {
        #expect(LibraryRowSetup(kind: .composers).subtitle == "Random, 9 faces")
        #expect(LibraryRowSetup(kind: .added).subtitle == "Albums, newest first, 9 covers")
        #expect(LibraryRowSetup(kind: .iphone).subtitle == "On this iPhone, newest first, 9 covers")
        var albums = LibraryRowSetup(kind: .albums)
        albums.choose("tiles", for: .form)
        albums.choose("6", for: .count)
        #expect(albums.subtitle == "Newest first, 6 tiles")
        #expect(LibraryRowSetup(kind: .favourites).subtitle == "Random, 9 faces and covers")
        #expect(LibraryRowSetup(kind: .pick).subtitle == "Sentence, from the whole library")
        #expect(LibraryRowSetup(kind: .links).subtitle == "Performers, Albums, Genres, Roles")
        var stored = LibraryRowSetup(kind: .links)
        stored.links = ["works", "favourites", "playlists", "composers"]
        #expect(stored.subtitle == "Favourites, Composers")
        stored.links = ["works"]
        #expect(stored.subtitle == "No links")
    }

    @Test func aSortThatTheTitleNamesIsNotRepeated() {
        var row = LibraryRowSetup(kind: .composers)
        row.choose("az", for: .sort)
        #expect(LibraryPage.title(of: row) == "Composers A to Z")
        #expect(row.subtitle == "9 faces")
    }

    // MARK: Editor

    @Test func addPutsTheRowBelowTheSelectedRowAndOpensItsSettings() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = try rows()
        let editor = LibraryEditor(rows: rows)
        editor.select(rows.rows[1].id)
        editor.add(.albums)
        #expect(kinds(rows) == [.pick, .composers, .albums, .favourites, .links, .added, .heard, .iphone])
        #expect(editor.selected == rows.rows[2].id)
        #expect(editor.level == .row(rows.rows[2].id))
    }

    @Test func addWithoutASelectionPutsTheRowAtTheTop() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = try rows()
        let editor = LibraryEditor(rows: rows)
        editor.add(.performers)
        #expect(kinds(rows) == [.performers, .pick, .composers, .favourites, .links, .added, .heard, .iphone])
    }

    @Test func worksAreNotOfferedOrAdded() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!LibraryRowSetup.addable.contains(.works))
        let rows = try rows()
        let editor = LibraryEditor(rows: rows)
        let before = rows.rows
        #expect(!editor.canAdd(.works))
        editor.add(.works)
        #expect(rows.rows == before)
    }

    @Test func aSecondDailyPickCannotBeAdded() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = try rows()
        let editor = LibraryEditor(rows: rows)
        // The default rows hold the pick already.
        #expect(!editor.canAdd(.pick))
        let before = rows.rows
        editor.level = .add
        editor.add(.pick)
        #expect(rows.rows == before)
        #expect(editor.level == .add)
    }

    @Test func deletingTheSelectedRowClearsTheSelectionAndLeavesItsLevel() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = try rows()
        let editor = LibraryEditor(rows: rows)
        let id = rows.rows[2].id
        editor.select(id)
        editor.delete(id)
        #expect(editor.selected == nil)
        #expect(editor.level == .list)
        #expect(kinds(rows) == [.pick, .composers, .links, .added, .heard, .iphone])
    }

    @Test func deletingAnotherRowKeepsTheSelection() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = try rows()
        let editor = LibraryEditor(rows: rows)
        let keep = rows.rows[0].id
        editor.select(keep)
        editor.delete(rows.rows[2].id)
        #expect(editor.selected == keep)
    }

    @Test func aSettingChangesTheStoredRowAtOnce() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = try rows()
        let editor = LibraryEditor(rows: rows)
        let id = rows.rows[1].id
        editor.select(id)
        editor.choose("performers", for: .source, ofRow: id)
        #expect(rows.rows[1].kind == .performers)
        #expect(rows.rows[1].id == id)
        editor.choose("az", for: .sort, ofRow: id)
        #expect(rows.rows[1].sort == .az)
    }

    @Test func backLeavesOneLevelAtATime() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = try rows()
        let editor = LibraryEditor(rows: rows)
        let id = rows.rows[1].id
        editor.select(id)
        editor.level = .choice(id, .sort)
        editor.back()
        #expect(editor.level == .row(id))
        editor.back()
        #expect(editor.level == .list)
        #expect(editor.selected == id)
    }

    @Test func aLevelOfAMissingRowShowsTheList() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let editor = LibraryEditor(rows: try rows())
        editor.level = .row("gone")
        #expect(editor.shownLevel == .list)
    }

    // MARK: Empty rows

    @Test func aRowThatTheTabHidesIsEmptyInTheEditor() {
        let standard = LibraryRows.standard
        let page = LibraryPageTests.page(rows: standard)
        let shown = standard.filter { page.shows($0.id) }.map(\.kind)
        // No favourites are marked, so the Favourites row has nothing to show.
        #expect(shown == [.pick, .composers, .links, .added, .iphone])
        #expect(!page.shows("no such row"))
        #expect(!LibraryPageTests.page(rows: [LibraryRowSetup(kind: .heard, id: "h")]).shows("h"))
    }

    // MARK: Reorder

    @Test func aStepMovesALineOnePlaceAndStopsAtTheEnds() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = try rows()
        let editor = LibraryEditor(rows: rows)
        let before = kinds(rows)
        let first = rows.rows[0].id
        editor.move(first, by: 1)
        #expect(kinds(rows) == [before[1], before[0]] + before.dropFirst(2))
        editor.move(first, by: -1)
        #expect(kinds(rows) == before)
        editor.move(first, by: -1)
        #expect(kinds(rows) == before)
        let last = rows.rows[rows.rows.count - 1].id
        editor.move(last, by: 1)
        #expect(kinds(rows) == before)
    }
}
