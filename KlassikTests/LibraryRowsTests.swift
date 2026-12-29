import Foundation
import Testing

@testable import Klassik

@MainActor
struct LibraryRowsTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    func defaults() throws -> UserDefaults { try #require(UserDefaults(suiteName: UUID().uuidString)) }

    private func store() -> DeviceStore {
        DeviceStore(server: URL(string: "https://music.example.org")!, username: "listener", folder: root)
    }

    /// Opens the rows as a launch does: the device file is read again each time.
    private func open(_ defaults: UserDefaults) -> (rows: LibraryRows, file: ListenerFile) {
        let file = ListenerFile(store: store())
        return (LibraryRows(file: file, defaults: defaults), file)
    }

    private func kinds(_ rows: LibraryRows) -> [LibraryRowKind] { rows.rows.map(\.kind) }

    @Test func startsWithTheDefaultRows() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = open(try defaults()).rows
        #expect(kinds(rows) == [.pick, .composers, .favourites, .links, .added, .heard, .iphone])
    }

    @Test func defaultRowsKeepTheirIdentityBetweenLaunches() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        let first = open(suite).rows.rows.map(\.id)
        #expect(open(suite).rows.rows.map(\.id) == first)
        #expect(Set(first).count == first.count)
    }

    @Test func listenerMovesARow() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = open(try defaults()).rows
        rows.move(fromOffsets: [2], toOffset: 1)
        #expect(kinds(rows) == [.pick, .favourites, .composers, .links, .added, .heard, .iphone])
        rows.move(fromOffsets: [1], toOffset: 3)
        #expect(kinds(rows) == [.pick, .composers, .favourites, .links, .added, .heard, .iphone])
    }

    @Test func moveAmongSomeRowsKeepsTheOthersInPlace() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = open(try defaults()).rows
        rows.insert(.albums, below: rows.rows[1].id)
        // pick, composers, albums, favourites. Only the others show.
        let shown = rows.rows.filter { $0.kind != .albums }.map(\.id)
        rows.move(fromOffsets: [2], toOffset: 1, among: shown)
        #expect(kinds(rows) == [.pick, .favourites, .albums, .composers, .links, .added, .heard, .iphone])
    }

    @Test func rowsSurviveARestart() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        let first = open(suite).rows
        first.move(fromOffsets: [2], toOffset: 1)
        first.insert(.albums, below: first.rows[1].id)
        let ids = first.rows.map(\.id)
        let second = open(suite).rows
        #expect(kinds(second) == [.pick, .favourites, .albums, .composers, .links, .added, .heard, .iphone])
        #expect(second.rows.map(\.id) == ids)
    }

    @Test func rowsAreStoredInTheDeviceFileNotInUserDefaults() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        let (rows, file) = open(suite)
        rows.move(fromOffsets: [2], toOffset: 1)
        #expect(
            file.data.library?.rows.map(\.kind) == [.pick, .favourites, .composers, .links, .added, .heard, .iphone])
        #expect(suite.object(forKey: Setting.legacyLibraryRows.rawValue) == nil)
    }

    @Test func resetGoesBackToTheDefaultRows() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        let rows = open(suite).rows
        rows.move(fromOffsets: [2], toOffset: 1)
        rows.reset()
        #expect(kinds(rows) == [.pick, .composers, .favourites, .links, .added, .heard, .iphone])
        #expect(kinds(open(suite).rows) == [.pick, .composers, .favourites, .links, .added, .heard, .iphone])
    }

    @Test func existingOrderMovesOnceFromUserDefaults() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        suite.set(["favourites", "composers"], forKey: Setting.legacyLibraryRows.rawValue)
        let (rows, file) = open(suite)
        #expect(kinds(rows) == [.favourites, .composers, .pick, .links, .added, .heard, .iphone])
        #expect(file.data.library != nil)
        #expect(suite.object(forKey: Setting.legacyLibraryRows.rawValue) == nil)

        // The old order is gone and cannot come back over a later change.
        rows.move(fromOffsets: [1], toOffset: 0)
        suite.set(["favourites", "composers"], forKey: Setting.legacyLibraryRows.rawValue)
        #expect(kinds(open(suite).rows) == [.composers, .favourites, .pick, .links, .added, .heard, .iphone])
    }

    @Test func oldOrderWithUnknownAndRepeatedNamesStaysWhole() {
        #expect(
            LibraryRows.legacyOrder(stored: ["favourites", "playlists", "favourites"])
                == [.favourites, .pick, .composers, .links, .added, .heard, .iphone])
        #expect(
            LibraryRows.legacyOrder(stored: ["favourites"]) == [
                .favourites, .pick, .composers, .links, .added, .heard, .iphone,
            ])
        #expect(
            LibraryRows.legacyOrder(stored: []) == [.pick, .composers, .favourites, .links, .added, .heard, .iphone])
    }

    @Test func oldOrderStaysInUserDefaultsWhenTheFileDoesNotLoad() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        suite.set(["favourites", "composers"], forKey: Setting.legacyLibraryRows.rawValue)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("damaged".utf8).write(to: store().url)
        let (rows, file) = open(suite)
        #expect(file.loadError != nil)
        #expect(suite.stringArray(forKey: Setting.legacyLibraryRows.rawValue) == ["favourites", "composers"])
        rows.move(fromOffsets: [1], toOffset: 0)
        #expect(file.loadError != nil)
        #expect(try Data(contentsOf: store().url) == Data("damaged".utf8))
    }

    @Test func insertPutsTheRowBelowTheGivenRow() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = open(try defaults()).rows
        let added = try #require(rows.insert(.albums, below: rows.rows[1].id))
        #expect(kinds(rows) == [.pick, .composers, .albums, .favourites, .links, .added, .heard, .iphone])
        #expect(rows.rows[2].id == added.id)
    }

    @Test func insertWithoutAGivenRowPutsTheRowAtTheTop() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = open(try defaults()).rows
        rows.insert(.albums, below: nil)
        #expect(kinds(rows) == [.albums, .pick, .composers, .favourites, .links, .added, .heard, .iphone])
        rows.insert(.performers, below: "no such row")
        #expect(kinds(rows) == [.performers, .albums, .pick, .composers, .favourites, .links, .added, .heard, .iphone])
    }

    @Test func storedWorksRowsFallAwayWithoutLosingOtherData() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let json = """
            {"favouriteWorks":["w"],"library":{"version":1,"rows":[
              {"id":"a","kind":"composers"},
              {"id":"b","kind":"works","source":"works"},
              {"id":"c","kind":"albums","count":6}]}}
            """
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: store().url)
        let (rows, file) = open(try defaults())
        #expect(file.loadError == nil)
        #expect(file.data.favouriteWorks == ["w"])
        #expect(rows.rows.map(\.id) == ["a", "c"])
        #expect(rows.rows.last?.count == 6)
    }

    @Test func listenerAddsTheSameKindMoreThanOnce() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = open(try defaults()).rows
        rows.insert(.composers, below: nil)
        #expect(kinds(rows) == [.composers, .pick, .composers, .favourites, .links, .added, .heard, .iphone])
        #expect(Set(rows.rows.map(\.id)).count == 8)
    }

    @Test func aSecondDailyPickIsRefused() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = open(try defaults()).rows
        // The default rows hold the pick already.
        #expect(rows.canInsert(.pick) == false)
        #expect(rows.insert(.pick, below: rows.rows[0].id) == nil)
        #expect(kinds(rows) == [.pick, .composers, .favourites, .links, .added, .heard, .iphone])
        #expect(rows.canInsert(.albums))
    }

    @Test func deletingTheDailyPickAllowsANewOne() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = open(try defaults()).rows
        let pick = try #require(rows.rows.first { $0.kind == .pick })
        rows.delete(pick.id)
        #expect(rows.canInsert(.pick))
        #expect(rows.insert(.pick, below: nil) != nil)
    }

    @Test func listenerDeletesARow() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        let rows = open(suite).rows
        rows.delete(rows.rows[1].id)
        #expect(kinds(rows) == [.pick, .favourites, .links, .added, .heard, .iphone])
        #expect(kinds(open(suite).rows) == [.pick, .favourites, .links, .added, .heard, .iphone])
        rows.delete("no such row")
        #expect(kinds(rows) == [.pick, .favourites, .links, .added, .heard, .iphone])
    }

    @Test func listenerDeletesEveryRow() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        let rows = open(suite).rows
        for row in rows.rows { rows.delete(row.id) }
        #expect(rows.rows.isEmpty)
        #expect(open(suite).rows.rows.isEmpty)
    }

    @Test func aNewRowStartsWithTheSettingsOfItsKind() {
        let composers = LibraryRowSetup(kind: .composers)
        #expect(composers.source == .composers)
        #expect(composers.sort == .random)
        #expect(composers.form == .faces)
        #expect(composers.count == 9)
        #expect(LibraryRowSetup(kind: .albums).sort == .newest)
        #expect(LibraryRowSetup(kind: .albums).form == .covers)
        #expect(LibraryRowSetup(kind: .heard).sort == .heard)
        #expect(LibraryRowSetup(kind: .links).form == .tiles)
        #expect(LibraryRowSetup(kind: .links).links == LibraryRowSetup.defaultLinks)
    }

    /// A build before role terms reads version 1 only: it drops a row with a role term there, and keeps a whole
    /// setup of version 2. A build before the switch terms does the same with version 3.
    @Test func aSetupTakesTheLowestVersionThatHoldsItsTerms() throws {
        func version(_ kinds: [RecentSearch.Term.Kind]) throws -> Int? {
            var row = LibraryRowSetup(kind: .albums)
            row.conditions = [kinds.map { RecentSearch.Term(kind: $0, name: "Name") }]
            let data = try JSONEncoder().encode(LibrarySetup(rows: [LibraryRowSetup(kind: .links), row]))
            return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["version"] as? Int
        }
        #expect(try version([.genre, .composer, .conductor, .performer, .iphone]) == 1)
        #expect(try version([.genre, .role]) == 2)
        #expect(try version([.genre, .favourite]) == 3)
        #expect(try version([.role, .unheard]) == 3)
        #expect(LibrarySetup.version == 3)
    }

    @Test func switchTermsSurviveARestart() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        let rows = open(suite).rows
        let id = rows.rows[1].id
        let conditions = [Search.Condition(terms: [.favourites, .onThisIPhone]), .init(terms: [.neverHeard])]
        rows.update(id) { $0.conditions = RecentSearch.terms(of: conditions) }
        let restored = open(suite)
        #expect(restored.file.data.library?.version == 3)
        #expect(restored.rows.rows.first { $0.id == id }?.searchConditions == conditions)
    }

    @Test func aRoleFilterSurvivesARestartAndItsRemovalReturnsToVersion1() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        let rows = open(suite).rows
        let id = rows.rows[1].id
        let piano = [[RecentSearch.Term(kind: .role, name: "Piano")]]
        rows.update(id) { $0.conditions = piano }

        let restored = open(suite)
        #expect(restored.file.data.library?.version == 2)
        #expect(restored.rows.rows.first { $0.id == id }?.conditions == piano)
        #expect(restored.rows.rows.count == LibraryRows.standard.count)
        restored.rows.update(id) { $0.conditions = [] }
        #expect(open(suite).file.data.library?.version == 1)
    }

    /// A build that does not know version 2 imports a backup as read, so the device file can hold conditions in the
    /// form of the backup.
    @Test func conditionsInTheFormOfABackupStillRead() throws {
        let json = """
            {"version":2,"rows":[{"id":"a","kind":"albums","conditions":[{"anyOf":[{"kind":"role","name":"Piano"}]}]}]}
            """
        let setup = try JSONDecoder().decode(LibrarySetup.self, from: Data(json.utf8))
        #expect(setup.rows.map(\.conditions) == [[[RecentSearch.Term(kind: .role, name: "Piano")]]])
    }

    @Test func storedFormRoundTrips() throws {
        var row = LibraryRowSetup(kind: .saved)
        row.conditions = [[RecentSearch.Term(kind: .composer, name: "Johann Sebastian Bach")]]
        row.sort = .az
        row.count = 12
        row.page = .grid
        let setup = LibrarySetup(rows: [row, LibraryRowSetup(kind: .links)])
        let decoded = try JSONDecoder().decode(LibrarySetup.self, from: JSONEncoder().encode(setup))
        #expect(decoded == setup)
    }

    /// The default links of an older build are the listener's setup once a row changed, so no load or edit rewrites them.
    @Test func aStoredLinkListKeepsItsLinks() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let json = """
            {"favouriteWorks":[],"library":{"version":1,"rows":[
              {"id":"a","kind":"links","links":["performers","works","albums","genres","roles","playlists"]},
              {"id":"b","kind":"links","links":["favourites","albums","composers"]},
              {"id":"c","kind":"links","links":[]},
              {"id":"d","kind":"albums"}]}}
            """
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: store().url)
        let suite = try defaults()
        let links = [
            ["performers", "works", "albums", "genres", "roles", "playlists"], ["favourites", "albums", "composers"],
            [], [],
        ]
        let rows = open(suite).rows
        #expect(rows.rows.map(\.links) == links)
        rows.update("d") { $0.count = 6 }
        #expect(open(suite).rows.rows.map(\.links) == links)
        #expect(open(suite).rows.rows.allSatisfy { $0.linkOrder == nil }, "A load or another edit stored an order")
    }

    /// The order needs no new version: every build reads the rows, and an older one drops only the order.
    @Test func theLinkOrderStaysBetweenLaunchesInTheSameVersion() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        let rows = open(suite).rows
        let id = try #require(rows.rows.first { $0.kind == .links }).id
        rows.update(id) { $0.toggle(.albums) }
        let opened = open(suite)
        let row = try #require(opened.rows.rows.first { $0.id == id })
        #expect(row.links == ["performers", "genres", "roles"])
        #expect(row.offeredLinks == [.performers, .albums, .genres, .roles, .composers, .favourites])
        #expect(opened.file.data.library?.version == 1)
    }

    /// The device file as 0.30.0 writes it: setup version 1, conditions as arrays, the six default links of that build
    /// and a recent search for a role. The first row carries a role, as version 2 stores it.
    @Test func rowsAndRoleFiltersOfVersion0300StillWork() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let json = """
            {"favouriteWorks":[],
             "recentSearches":[{"id":"7E0D8D2B-5C0B-4E0E-9B0E-3B1B1B1B1B1B","text":"",
               "conditions":[[{"kind":"role","name":"Piano"}]]}],
             "library":{"version":VERSION,"rows":[
              {"id":"a","kind":"composers","source":"composers","searchText":"","sort":"random","form":"faces","count":9,
               "links":[],"conditions":[[{"kind":"KIND","name":"Piano"}]]},
              {"id":"b","kind":"composers","source":"composers","searchText":"","sort":"random","form":"faces","count":9,
               "links":[],"conditions":[[{"kind":"conductor","name":"Karl Böhm"}]]},
              {"id":"c","kind":"links","source":"library","searchText":"","sort":"random","form":"tiles","count":9,
               "links":["performers","works","albums","genres","roles","playlists"],"conditions":[]}]}}
            """
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (version, kind) in [("1", "genre"), ("2", "role")] {
            let file = json.replacing("VERSION", with: version).replacing("KIND", with: kind)
            try Data(file.utf8).write(to: store().url)
            let opened = open(try defaults())
            let page = LibraryPageTests.page(rows: opened.rows.rows, index: RolesPageTests.index)
            #expect(
                page.sections.map { $0.cards.map(\.name) } == [[RolesPageTests.schubert], [RolesPageTests.mozart], []])
            #expect(page.sections.last?.links.map(\.id) == ["performers", "albums", "genres", "roles"])

            let search = try #require(opened.file.data.recentSearches.first)
            let conditions = search.conditions.map { Search.Condition(terms: $0.map(\.searchTerm)) }
            #expect(RolesPageTests.filters.recordings(matching: conditions).count == 3)
        }
    }

    @Test func aRowWithoutAPageFormOpensTheStandardForm() throws {
        let json = #"{"version":1,"rows":[{"id":"a","kind":"albums"},{"id":"b","kind":"composers","page":"grouped"}]}"#
        let setup = try JSONDecoder().decode(LibrarySetup.self, from: Data(json.utf8))
        #expect(setup.rows.map(\.page) == [nil, nil])
    }

    @Test func unknownKindsFallAway() throws {
        let json = """
            {"version":1,"rows":[
              {"id":"a","kind":"playlists"},
              {"id":"b","kind":"albums","sort":"newest","form":"covers","count":6},
              {"id":"c","kind":"composers","sort":"sideways"}]}
            """
        let setup = try JSONDecoder().decode(LibrarySetup.self, from: Data(json.utf8))
        #expect(setup.rows.map(\.id) == ["b"])
        #expect(setup.rows.first?.count == 6)
    }

    @Test func aStoredSecondDailyPickFallsAway() throws {
        let json = """
            {"version":1,"rows":[{"id":"a","kind":"pick"},{"id":"b","kind":"pick"},{"id":"c","kind":"albums"}]}
            """
        let setup = try JSONDecoder().decode(LibrarySetup.self, from: Data(json.utf8))
        #expect(setup.rows.map(\.id) == ["a", "c"])
    }

    /// A device file of a newer build: a setup with an unknown row kind, an unknown field and a changed shape.
    private let newerFile = """
        {"favouriteWorks":["w"],"library":{"version":4,"rows":{"order":[{"id":"a","kind":"playlists","tags":[1,2.5,null,true]}]},"extra":"x"}}
        """

    /// The `library` value of a device file, as bytes with sorted keys.
    private func libraryBytes(_ file: Data) throws -> Data {
        let object = try #require(try JSONSerialization.jsonObject(with: file) as? [String: Any])
        return try JSONSerialization.data(withJSONObject: try #require(object["library"]), options: .sortedKeys)
    }

    @Test func aNewerFormIsNeitherShownNorOverwritten() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = try defaults()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(newerFile.utf8).write(to: store().url)
        let before = try libraryBytes(Data(contentsOf: store().url))

        let file = ListenerFile(store: store())
        #expect(file.loadError == nil)
        let rows = LibraryRows(file: file, defaults: suite)
        #expect(kinds(rows) == [.pick, .composers, .favourites, .links, .added, .heard, .iphone])
        rows.move(fromOffsets: [1], toOffset: 0)
        rows.insert(.works, below: nil)
        rows.delete(rows.rows[0].id)
        rows.reset()

        var changed = file.data
        changed.favouriteWorks.insert("w2")
        try file.save(changed)
        let after = try Data(contentsOf: store().url)
        #expect(try libraryBytes(after) == before)
        #expect(ListenerFile(store: store()).data.favouriteWorks == ["w", "w2"])
    }

    @Test func aSetupThatDoesNotReadStillLetsTheRestOfTheFileLoad() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let broken = [
            #"{"favouriteWorks":["w"],"library":{"version":"two","rows":[]}}"#,
            #"{"favouriteWorks":["w"],"library":{"version":1,"rows":"none"}}"#,
            #"{"favouriteWorks":["w"],"library":[1,2]}"#,
            #"{"favouriteWorks":["w"],"library":{"rows":[]}}"#,
        ]
        for json in broken {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data(json.utf8).write(to: store().url)
            let before = try libraryBytes(Data(contentsOf: store().url))
            let file = ListenerFile(store: store())
            #expect(file.loadError == nil)
            #expect(file.data.favouriteWorks == ["w"])
            let rows = LibraryRows(file: file, defaults: try defaults())
            #expect(kinds(rows) == [.pick, .composers, .favourites, .links, .added, .heard, .iphone])
            var changed = file.data
            changed.favouriteWorks.insert("w2")
            try file.save(changed)
            #expect(try libraryBytes(Data(contentsOf: store().url)) == before)
        }
    }

    @Test func aFileWithoutLibraryRowsStillLoads() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(#"{"favouriteWorks":["w"]}"#.utf8).write(to: store().url)
        let file = ListenerFile(store: store())
        #expect(file.loadError == nil)
        #expect(file.data.library == nil)
    }
}
