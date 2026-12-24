import Foundation
import Testing

@testable import Klassik

struct LibraryTests {
    static func song(
        _ id: String, album: String = "a1", genre: String? = nil, work: String? = nil, movement: String? = nil,
        composer: String? = nil
    ) -> Song {
        Song(
            id: id, title: id, albumId: album, genre: genre, genres: genre.map { [Song.Genre(name: $0)] },
            contributors: composer.map { [Song.Contributor(role: "composer", artist: Song.Artist(id: "c", name: $0))] },
            works: work.map { [Song.Work(name: $0)] }, movements: movement.map { [Song.Movement(name: $0)] })
    }

    static func rule(_ checks: ClassicalFilter.Check...) -> ClassicalFilter.Rule {
        ClassicalFilter.Rule(checks: checks)
    }

    @Test(arguments: ["Classical > Orchestral", "classical", "Neoclassical"])
    func genreMatchesAnywhereIgnoringCase(genre: String) {
        #expect(ClassicalFilter().matches(Self.song("t", genre: genre)))
    }

    /// Work and composer tags also occur on pop albums.
    @Test func defaultNeedsWorkAndMovementTogether() {
        let filter = ClassicalFilter()
        #expect(filter.matches(Self.song("t", genre: "Pop", work: "Symphony No. 5", movement: "Allegro con brio")))
        #expect(!filter.matches(Self.song("t", genre: "Proll", work: "Helga", composer: "Helga")))
        #expect(!filter.matches(Self.song("t", genre: "Jazz", composer: "Mozart")))
    }

    @Test func allChecksOfARuleMustMatch() {
        let filter = ClassicalFilter(rules: [
            Self.rule(.init(kind: .hasComposer), .init(kind: .genreDoesNotContain, text: "Pop"))
        ])
        #expect(filter.matches(Self.song("t", genre: "Jazz", composer: "Mozart")))
        #expect(!filter.matches(Self.song("t", genre: "Pop", composer: "Mozart")))
        #expect(!filter.matches(Self.song("t", genre: "Jazz")))
    }

    /// A check the listener is still typing must not let the whole library in.
    @Test func emptyRulesAndEmptyTextMatchNothing() {
        let song = Self.song("t", genre: "Classical", work: "W", movement: "M", composer: "C")
        #expect(!ClassicalFilter(rules: []).matches(song))
        #expect(!ClassicalFilter(rules: [Self.rule()]).matches(song))
        #expect(!ClassicalFilter(rules: [Self.rule(.init(kind: .genreContains, text: " "))]).matches(song))
        #expect(!ClassicalFilter(rules: [Self.rule(.init(kind: .genreDoesNotContain))]).matches(song))
    }

    /// The device keeps the classical rules as JSON under fixed keys, so saved rules load.
    @Test func savedRulesLoadAndKeepTheirKey() throws {
        let check = #"{"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"genreContains","text":"Oper"}"#
        let saved = Data(#"{"rules":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","conditions":[\#(check)]}]}"#.utf8)
        let filter = try JSONDecoder().decode(ClassicalFilter.self, from: saved)
        #expect(filter.rules.map(\.checks) == [[ClassicalFilter.Check(kind: .genreContains, text: "Oper")]])
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(filter)) as? [String: Any]
        let rule = (written?["rules"] as? [[String: Any]])?.first
        #expect(rule?["conditions"] != nil)
    }

    @Test func albumCountsWhenMostTracksMatch() {
        let songs = [
            Self.song("c1", album: "classical", genre: "Classical"),
            Self.song("c2", album: "classical", genre: "Classical"),
            Self.song("c3", album: "classical", genre: "Soundtrack"),
            Self.song("p1", album: "pop", genre: "Pop"),
            Self.song("p2", album: "pop", genre: "Classical"),
        ]
        #expect(ClassicalFilter().classical(songs).map(\.id) == ["c1", "c2", "c3"])
    }

    @Test func nonClassicalSinglesNeedAnAlbumThatPassesTheRules() {
        let songs = [
            Self.song("single", album: "Singles", genre: "Pop"),
            Self.song("a", album: "Recital", genre: "Classical"),
            Self.song("b", album: "Recital", genre: "Classical"),
            Self.song("encore", album: "Recital", genre: "Pop"),
        ]
        let filter = ClassicalFilter()
        #expect(filter.classical(songs).map(\.id) == ["a", "b", "encore"])
        let pop = ClassicalFilter(rules: [Self.rule(.init(kind: .genreContains, text: "Pop"))])
        #expect(pop.classical(songs).map(\.id) == ["single"])
    }

    /// The tags of the fixture concerto as Navidrome 0.64.2 returns them.
    @Test func decodesOpenSubsonicClassicalFields() throws {
        let json = #"""
            {"subsonic-response":{"status":"ok","version":"1.16.1","openSubsonic":true,"searchResult3":{"song":[
            {"id":"s1","title":"Piano Concerto No. 21 in C major, K. 467: III. Allegro vivace assai","album":"Mozart: Piano Concertos 21 & 23",
            "albumId":"a1","track":3,"discNumber":1,"year":1999,"duration":4,"suffix":"mp3","genre":"Classical > Concerto",
            "genres":[{"name":"Classical > Concerto"}],"displayComposer":"Wolfgang Amadeus Mozart",
            "contributors":[{"role":"composer","artist":{"id":"c1","name":"Wolfgang Amadeus Mozart"}},
            {"role":"performer","subRole":"Piano","artist":{"id":"p1","name":"Daniel Keys"}}],
            "works":[{"name":"Piano Concerto No. 21 in C major, K. 467"}],
            "movements":[{"name":"Allegro vivace assai","number":3,"count":3}],"musicBrainzId":"","isrc":[]}]}}}
            """#
        let song = try #require(SubsonicClient.decode(Data(json.utf8)).searchResult3?.song?.first)
        #expect(song.works?.first?.name == "Piano Concerto No. 21 in C major, K. 467")
        #expect(song.movements?.first == Song.Movement(name: "Allegro vivace assai", number: 3, count: 3))
        #expect(song.contributors?.last?.subRole == "Piano")
        #expect(song.displayComposer == "Wolfgang Amadeus Mozart")
    }

    /// The change dates of Navidrome 0.64.2.
    @Test func decodesChangeMarkerFields() throws {
        let indexes =
            #"{"subsonic-response":{"status":"ok","version":"1.16.1","indexes":{"lastModified":1792286960000}}}"#
        let scan =
            #"{"subsonic-response":{"status":"ok","version":"1.16.1","scanStatus":{"scanning":false,"lastScan":"2026-10-18T01:29:20Z"}}}"#
        #expect(try SubsonicClient.decode(Data(indexes.utf8)).indexes?.lastModified == 1_792_286_960_000)
        #expect(try SubsonicClient.decode(Data(scan.utf8)).scanStatus?.lastScan == "2026-10-18T01:29:20Z")
    }

    @MainActor @Test func fetchesPagesUntilShortPage() async throws {
        var offsets: [Int] = []
        let songs = try await Library.fetchAll(pageSize: 2) { offset in
            offsets.append(offset)
            return Array((0..<5).map { Self.song("t\($0)") }[offset..<min(offset + 2, 5)])
        }
        #expect(songs.count == 5)
        #expect(offsets == [0, 2, 4])
    }

    @Test func cacheRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/library.json")
        let cache = LibraryCache(
            server: URL(string: "https://music.example.org")!, username: "joe",
            syncedAt: Date(timeIntervalSince1970: 0),
            songs: [Self.song("t1", genre: "Classical", work: "W")])
        try cache.write(to: url)
        let read = try LibraryCache.read(from: url)
        #expect(read.songs == cache.songs)
        #expect(read.marker == nil)
        #expect(read.server == cache.server)
    }

    /// A cache from before a new song field must not skip the sync, or the field stays empty until the server
    /// changes.
    @Test func aCacheWithoutTheCurrentFormatIsNotCurrent() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/library.json")
        let cache = LibraryCache(
            server: URL(string: "https://music.example.org")!, username: "joe",
            syncedAt: Date(timeIntervalSince1970: 0), songs: [], marker: "m")
        #expect(cache.isCurrent)
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(cache)) as? [String: Any])
        json["format"] = nil
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let read = try LibraryCache.read(from: url)
        #expect(!read.isCurrent)
        #expect(read.marker == "m")
    }

    /// Format 2 caches lack the album artist that merges an album the server splits by date.
    @Test func aFormatTwoCacheIsNotCurrent() {
        var cache = LibraryCache(
            server: URL(string: "https://music.example.org")!, username: "joe",
            syncedAt: Date(timeIntervalSince1970: 0), songs: [], marker: "m")
        cache.format = 2
        #expect(!cache.isCurrent)
    }

    @Test func aSongKeepsItsCoverArt() throws {
        let json = #"{"id":"t1","title":"Allegro","coverArt":"al-1"}"#
        #expect(try JSONDecoder().decode(Song.self, from: Data(json.utf8)).coverArt == "al-1")
    }

    @MainActor @Test func filterIsKeptOnDevice() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        let filter = ClassicalFilter(rules: [Self.rule(.init(kind: .genreContains, text: "Oper"))])
        Library(cacheURL: url, defaults: defaults).filter = filter
        #expect(Library(cacheURL: url, defaults: defaults).filter == filter)
    }

    @MainActor @Test func otherAlbumWorkHeadingsHaveNoRecordingPage() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "library.json")
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let credentials = ServerCredentials(
            url: URL(string: "https://music.example.org")!, username: "joe", password: "test")
        let songs = [
            Self.song("m1", work: "Sonata", movement: "Allegro", composer: "Composer"),
            Self.song("m2", work: "Sonata", movement: "Adagio", composer: "Composer"),
            Self.song("p1", genre: "Pop"),
            Self.song("p2", genre: "Pop"),
            Self.song("p3", genre: "Pop"),
        ]
        try LibraryCache(server: credentials.url, username: credentials.username, syncedAt: .now, songs: songs)
            .write(to: url)
        let library = Library(cacheURL: url, defaults: defaults)
        await library.load(for: credentials)

        let album = try #require(library.otherAlbums.first)
        #expect(library.album(album.id)?.id == album.id)
        #expect(album.showsWorkHeadings)
        let part = try #require(album.blocks.first?.part)
        #expect(Page(albumPart: part, in: library) == nil)

        library.filter = ClassicalFilter(rules: [
            Self.rule(.init(kind: .hasWork)), Self.rule(.init(kind: .genreContains, text: "Pop")),
        ])
        let page = Page(albumPart: part, in: library)
        #expect(page == .recording(work: part.workID, recording: part.recordingID))
        #expect(library.recording(work: part.workID, recording: part.recordingID) != nil)
    }

    /// `results(for:)` reuses one search for every text, so a new index must replace it.
    @MainActor @Test func aSearchFollowsAChangeOfTheIndex() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let credentials = ServerCredentials(
            url: URL(string: "https://music.example.org")!, username: "joe", password: "test")
        let songs = [
            Self.song("s1", album: "sonatas", genre: "Classical", work: "Sonata", composer: "Mozart"),
            Self.song("o1", album: "operas", genre: "Opera", work: "Aida", composer: "Verdi"),
        ]
        let url = directory.appending(path: "library.json")
        try LibraryCache(server: credentials.url, username: credentials.username, syncedAt: .now, songs: songs)
            .write(to: url)
        let library = Library(cacheURL: url, defaults: defaults)
        library.filter = ClassicalFilter(rules: [Self.rule(.init(kind: .genreContains, text: "Classical"))])
        await library.load(for: credentials)

        #expect(await !library.results(for: "sonata").isEmpty)
        #expect(await library.results(for: "aida").isEmpty)

        library.filter = ClassicalFilter(rules: [Self.rule(.init(kind: .genreContains, text: "Opera"))])

        #expect(await library.results(for: "sonata").isEmpty)
        #expect(await !library.results(for: "aida").isEmpty)
    }

    /// The filter terms build off the main actor after each change of the index, so the sheet follows the index.
    @MainActor @Test func theFiltersFollowAChangeOfTheIndex() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let credentials = ServerCredentials(
            url: URL(string: "https://music.example.org")!, username: "joe", password: "test")
        let songs = [
            Self.song("s1", album: "sonatas", genre: "Classical", work: "Sonata", composer: "Mozart"),
            Self.song("o1", album: "operas", genre: "Opera", work: "Aida", composer: "Verdi"),
        ]
        let url = directory.appending(path: "library.json")
        try LibraryCache(server: credentials.url, username: credentials.username, syncedAt: .now, songs: songs)
            .write(to: url)
        let library = Library(cacheURL: url, defaults: defaults)
        // The sheet shows no total and no "no term" line while the first build runs.
        #expect(!library.hasSearchFilters)
        library.filter = ClassicalFilter(rules: [Self.rule(.init(kind: .genreContains, text: "Classical"))])
        await library.load(for: credentials)

        func composers() -> [String] {
            let filters = library.searchFilters
            return filters.choices(in: .composers, conditions: [], pool: filters.pool(of: nil)).map(\.term.name)
        }
        func settle(on expected: [String]) async throws {
            var waits = 0
            while composers() != expected, waits < 500 {
                try await Task.sleep(for: .milliseconds(10))
                waits += 1
            }
        }

        try await settle(on: ["Mozart"])
        #expect(composers() == ["Mozart"])
        #expect(library.hasSearchFilters)

        library.filter = ClassicalFilter(rules: [Self.rule(.init(kind: .genreContains, text: "Opera"))])

        try await settle(on: ["Verdi"])
        #expect(composers() == ["Verdi"])
    }

    /// The app starts with an empty library, so the first terms belong to no recording. The sheet must not claim
    /// that a kind has no term while the terms of the real library still build.
    @MainActor @Test func theTermsOfAnOlderIndexDoNotCountAsBuilt() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let credentials = ServerCredentials(
            url: URL(string: "https://music.example.org")!, username: "joe", password: "test")
        let url = directory.appending(path: "library.json")
        try LibraryCache(
            server: credentials.url, username: credentials.username, syncedAt: .now, songs: RolesPageTests.songs
        )
        .write(to: url)
        let library = Library(cacheURL: url, defaults: defaults)
        func roles() -> [String] {
            let filters = library.searchFilters
            return filters.choices(in: .roles, conditions: [], pool: filters.pool(of: nil)).map(\.term.name).sorted()
        }
        func settle() async throws {
            var waits = 0
            while !library.hasSearchFilters, waits < 500 {
                try await Task.sleep(for: .milliseconds(10))
                waits += 1
            }
        }

        library.filter = ClassicalFilter(rules: [Self.rule(.init(kind: .genreContains, text: "No such genre"))])
        await library.load(for: credentials)
        try await settle()
        #expect(library.hasSearchFilters)
        #expect(roles().isEmpty)

        // The build hands its terms over on the main actor, so it cannot end before the next suspension.
        library.filter = ClassicalFilter(rules: [Self.rule(.init(kind: .genreContains, text: "Piano"))])
        #expect(!library.hasSearchFilters)

        try await settle()
        #expect(library.hasSearchFilters)
        #expect(roles() == ["piano"])
    }
}
