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

        library.filter = ClassicalFilter([[.hasWork, .genreContains("Pop")]])
        await library.filterBuild?.value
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
        await library.load(for: credentials)
        library.filter = ClassicalFilter([[.genreContains("Classical")]])
        await library.filterBuild?.value

        #expect(await !library.results(for: "sonata").isEmpty)
        #expect(await library.results(for: "aida").isEmpty)

        library.filter = ClassicalFilter([[.genreContains("Opera")]])
        await library.filterBuild?.value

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
        await library.load(for: credentials)
        library.filter = ClassicalFilter([[.genreContains("Classical")]])
        await library.filterBuild?.value

        func composers() -> [String] {
            let filters = library.searchFilters
            return filters.choices(in: .composers, conditions: [], pool: filters.pool(of: nil)).map(\.term.name)
        }
        func settle(on expected: [String]) async throws {
            var waits = 0
            // The terms of the last index can equal the expected ones, so the wait also asks for the new build.
            while !library.hasSearchFilters || composers() != expected, waits < 500 {
                try await Task.sleep(for: .milliseconds(10))
                waits += 1
            }
        }

        try await settle(on: ["Mozart"])
        #expect(composers() == ["Mozart"])
        #expect(library.hasSearchFilters)

        library.filter = ClassicalFilter([[.genreContains("Opera")]])
        await library.filterBuild?.value

        try await settle(on: ["Verdi"])
        #expect(composers() == ["Verdi"])
    }

    /// What the search terms say at each change of the index.
    @MainActor private final class Seen {
        var composers: [[String]] = []
        var ready: [Bool] = []
        var eligibleAlbums: [Set<String>] = []
        var indexComposers: [[String]] = []
        var coverSources: [[String]] = []
    }

    /// Search narrows the results of the index by its terms. Terms of another index would drop the new recordings, so
    /// an edit of the classical filter changes both in one step.
    @MainActor @Test func anEditOfTheFilterChangesTheIndexAndItsTermsTogether() async throws {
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
        ].map { song in
            var song = song
            song.coverArt = song.id
            return song
        }
        let url = directory.appending(path: "library.json")
        try LibraryCache(server: credentials.url, username: credentials.username, syncedAt: .now, songs: songs)
            .write(to: url)
        let library = Library(cacheURL: url, defaults: defaults)
        await library.load(for: credentials)

        let seen = Seen()
        library.classicalChanged = { covers in
            let filters = library.searchFilters
            let choices = filters.choices(in: .composers, conditions: [], pool: filters.pool(of: nil))
            seen.composers.append(choices.map(\.term.name))
            seen.ready.append(library.hasSearchFilters)
            seen.eligibleAlbums.append(covers.eligibleAlbums)
            seen.indexComposers.append(library.index.composers.map(\.name))
            seen.coverSources.append(covers.discJobs.map(\.source))
        }
        for genre in ["Opera", "Classical"] {
            library.filter = ClassicalFilter([[.genreContains(genre)]])
            await library.filterBuild?.value
        }
        let version = library.indexVersion
        library.filter = ClassicalFilter([[.hasWork]])
        let earlier = try #require(library.filterBuild)
        library.filter = ClassicalFilter([[.genreContains("Opera")]])
        await library.filterBuild?.value
        await earlier.value
        library.classicalChanged = nil

        #expect(earlier.isCancelled)
        #expect(library.indexVersion == version + 1)
        #expect(seen.composers == [["Verdi"], ["Mozart"], ["Verdi"]])
        #expect(seen.indexComposers == seen.composers)
        #expect(seen.coverSources == [["o1"], ["s1"], ["o1"]])
        #expect(seen.ready == [true, true, true])
        #expect(seen.eligibleAlbums == [Set(["operas"]), Set(["sonatas"]), Set(["operas"])])
    }

    /// A newer edit of the filter must not leave the older build of a large index running.
    @Test func aCancelEndsARunningIndexBuild() {
        let songs = (1...20).map { Self.song("s\($0)", album: "a\($0)", work: "Work \($0)", composer: "Mozart") }
        var checks = 0
        #expect(throws: CancellationError.self) {
            try WorkIndex(songs: songs) {
                checks += 1
                if checks == 5 { throw CancellationError() }
            }
        }
        #expect(checks == 5)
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

        await library.load(for: credentials)
        library.filter = ClassicalFilter([[.genreContains("No such genre")]])
        await library.filterBuild?.value
        try await settle()
        #expect(library.hasSearchFilters)
        #expect(roles().isEmpty)

        library.filter = ClassicalFilter([[.genreContains("Piano")]])
        await library.filterBuild?.value
        try await settle()
        #expect(library.hasSearchFilters)
        #expect(roles() == ["piano"])
    }
}

/// The cache file of a library, for the tests that start with one.
extension LibraryCache {
    static func read(from url: URL) throws -> LibraryCache { try #require(try JSONFile.read(Self.self, from: url)) }

    func write(to url: URL) throws { try JSONFile.write(self, to: url) }
}
