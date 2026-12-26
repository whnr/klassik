import Foundation
import Testing

@testable import Klassik

/// The classical filter as the app sees it: a `Library` on a device, with a cached server library.
@MainActor
struct ClassicalFilterTests {
    /// One device: its settings and the cached library of one listener.
    @MainActor
    private final class Device {
        let suite = "ClassicalFilterTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let cache = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")

        init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }

        /// Starts the app on the cached songs, without a server.
        func launch(_ songs: [Song], as listener: ServerCredentials = joe) async throws -> Library {
            try LibraryCache(server: listener.url, username: listener.username, syncedAt: .now, songs: songs)
                .write(to: cache)
            let library = Library(cacheURL: cache, defaults: defaults)
            await library.load(for: listener)
            return library
        }

        func clear() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: cache)
        }
    }

    nonisolated static let joe = ServerCredentials(
        url: URL(string: "https://music.example.org")!, username: "joe", password: "test")
    nonisolated static let ann = ServerCredentials(
        url: URL(string: "https://music.example.org")!, username: "ann", password: "test")

    private typealias Term = ClassicalFilter.Term

    /// One album for each song, so a song passes when its track matches.
    private func song(
        _ id: String, genre: String? = nil, work: String? = nil, movement: String? = nil, composer: String? = nil
    ) -> Song {
        LibraryTests.song(id, album: id, genre: genre, work: work, movement: movement, composer: composer)
    }

    private func passing(_ filter: ClassicalFilter, _ songs: [Song]) async throws -> [String] {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch(songs)
        library.filter = filter
        await library.filterBuild?.value
        return library.classical.map(\.id)
    }

    // MARK: Terms and conditions

    @Test func termsJoinWithOrAndConditionsWithAnd() async throws {
        let songs = [
            song("both", genre: "Opera", work: "Aida"), song("other", genre: "Piano", work: "Sonata"),
            song("noWork", genre: "Opera"), song("pop", genre: "Pop", work: "Helga"),
        ]
        let filter = ClassicalFilter([[.genre("Opera"), .genre("Piano")], [.hasWork]])
        #expect(try await passing(filter, songs) == ["both", "other"])
    }

    @Test func eachTermReadsItsTag() async throws {
        let songs = [
            song("a", genre: "Classical > Opera", work: "Aida"), song("b", genre: "Opera", movement: "Act I"),
            song("c", genre: "Pop", composer: "Joe"), song("d"),
        ]
        let expected: [(Term, [String])] = [
            (.genre("opera"), ["b"]), (.genreContains("OPÉRA"), ["a", "b"]),
            (.genreDoesNotContain("opera"), ["c", "d"]),
            (.hasWork, ["a"]), (.hasMovement, ["b"]), (.hasComposer, ["c"]),
        ]
        for (term, ids) in expected {
            #expect(try await passing(ClassicalFilter([[term]]), songs) == ids, "\(term)")
        }
    }

    /// "Does not contain" joins like any other term.
    @Test func doesNotContainJoinsWithOrToo() async throws {
        let songs = [song("pop", genre: "Pop"), song("popWork", genre: "Pop", work: "W"), song("jazz", genre: "Jazz")]
        let filter = ClassicalFilter([[.genreDoesNotContain("pop"), .hasWork]])
        #expect(try await passing(filter, songs) == ["popWork", "jazz"])
    }

    @Test func anEmptyFilterOrTextMatchesNothing() async throws {
        let songs = [song("t", genre: "Classical", work: "W", movement: "M", composer: "C")]
        for filter in [
            ClassicalFilter([]), ClassicalFilter([[]]), ClassicalFilter([[.genreContains(" ")]]),
            ClassicalFilter([[.genreDoesNotContain("")]]), ClassicalFilter([[.genre("")]]),
        ] {
            #expect(try await passing(filter, songs).isEmpty, "\(filter)")
        }
    }

    // MARK: Default

    @Test func theDefaultNeedsAClassicalGenreAndAWork() async throws {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch([
            song("c", genre: "Neoclassical", work: "Sonata"), song("noWork", genre: "Classical"),
            song("pop", genre: "Pop", work: "Helga", movement: "I", composer: "Helga"),
        ])
        #expect(library.filter == ClassicalFilter([[.genreContains("Classical")], [.hasWork]]))
        #expect(library.classical.map(\.id) == ["c"])
    }

    @Test func theDefaultHoldsKlassikWhenTheLibraryHasSuchAGenre() async throws {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch([
            song("k", genre: "Klassik/Oper", work: "Fidelio"), song("c", genre: "Classical", work: "Sonata"),
        ])
        #expect(
            library.filter == ClassicalFilter([[.genreContains("Classical"), .genreContains("Klassik")], [.hasWork]]))
        #expect(library.classical.map(\.id) == ["k", "c"])
    }

    @Test func restoreBringsTheDefaultBack() async throws {
        let device = try Device()
        defer { device.clear() }
        let songs = [song("c", genre: "Classical", work: "Sonata"), song("o", genre: "Opera")]
        let library = try await device.launch(songs)
        library.filter = ClassicalFilter([[.genre("Opera")]])
        await library.filterBuild?.value
        #expect(library.classical.map(\.id) == ["o"])
        library.restoreDefaultFilter()
        await library.filterBuild?.value
        #expect(library.filter == library.defaultFilter)
        #expect(library.classical.map(\.id) == ["c"])
        #expect(try await device.launch(songs).filter == library.defaultFilter)
    }

    // MARK: Albums

    @Test func anAlbumCountsWhenMoreThanHalfOfItsTracksMatch() async throws {
        func track(_ id: String, _ album: String, _ genre: String) -> Song {
            LibraryTests.song(id, album: album, genre: genre)
        }
        let songs = [
            track("m1", "most", "Classical"), track("m2", "most", "Classical"), track("m3", "most", "Soundtrack"),
            track("h1", "half", "Pop"), track("h2", "half", "Classical"),
        ]
        #expect(try await passing(ClassicalFilter([[.genreContains("Classical")]]), songs) == ["m1", "m2", "m3"])
    }

    // MARK: Totals

    @Test func theTotalsFollowEachEditAndAgreeWithTheIndex() async throws {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch([
            song("a", genre: "Classical", work: "Sonata", composer: "Mozart"),
            song("b", genre: "Classical", work: "Sonata", composer: "Mozart"),
            song("c", genre: "Classical", work: "Sonata", composer: "Haydn"),
            song("d", genre: "Opera", work: "Aida", composer: "Verdi"), song("e", genre: "Pop"),
        ])
        #expect(library.albumCount == 5)
        let edits: [(ClassicalFilter, [Int])] = [
            (library.filter, [2, 2, 3]), (ClassicalFilter([[.hasWork]]), [3, 3, 4]),
            (ClassicalFilter([[.genre("Pop")]]), [0, 0, 1]), (ClassicalFilter([]), [0, 0, 0]),
        ]
        for (filter, expected) in edits {
            library.filter = filter
            await library.filterBuild?.value
            let totals = library.totals
            #expect([totals.composers, totals.works, totals.albums] == expected, "\(filter)")
            #expect(totals.composers == library.index.composers.count)
            #expect(totals.albums == library.index.albums.count)
        }
    }

    /// Two edits in one turn start two builds. The older one must not show its part of the library.
    @Test func theLastEditWins() async throws {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch([song("p", genre: "Pop"), song("j", genre: "Jazz")])
        library.filter = ClassicalFilter([[.genre("Pop")]])
        let first = library.filterBuild
        library.filter = ClassicalFilter([[.genre("Jazz")]])
        await first?.value
        await library.filterBuild?.value
        #expect(library.classical.map(\.id) == ["j"])
        #expect(library.totals.albums == 1)
    }

    // MARK: On the device and in a backup

    @Test func theDeviceKeepsOneFilterForEachServerAndUser() async throws {
        let device = try Device()
        defer { device.clear() }
        let songs = [song("o", genre: "Opera")]
        let filter = ClassicalFilter([[.genre("Opera"), .genreDoesNotContain("Pop")], [.hasWork, .hasMovement]])
        let library = try await device.launch(songs)
        library.filter = filter
        #expect(try await device.launch(songs, as: Self.ann).filter == library.defaultFilter)
        #expect(try await device.launch(songs).filter == filter)
    }

    /// No version converts the rules of an older one.
    @Test func savedRulesOfAnOlderVersionGiveTheDefault() async throws {
        let device = try Device()
        defer { device.clear() }
        let rules = Data(#"{"rules":[{"conditions":[{"kind":"genreContains","text":"Oper"}]}]}"#.utf8)
        device.defaults.set(rules, forKey: "library.filter.rules")
        device.defaults.set(rules, forKey: Library.deviceFilterKey(of: Self.joe))
        let library = try await device.launch([song("o", genre: "Oper"), song("c", genre: "Classical", work: "W")])
        #expect(library.filter == library.defaultFilter)
        #expect(library.classical.map(\.id) == ["c"])
    }

    @Test func aBackupCarriesTheFilterToAnotherDevice() async throws {
        let old = try Device()
        let new = try Device()
        defer {
            old.clear()
            new.clear()
        }
        let songs = [song("o", genre: "Opera", work: "Aida"), song("p", genre: "Pop", work: "Helga")]
        let filter = ClassicalFilter([[.genreContains("Oper")], [.hasWork]])
        try await old.launch(songs).filter = filter
        let settings = BackupSettings.read(old.defaults, of: Self.joe)
        #expect(
            settings[Library.filterKey]
                == .object([
                    "conditions": .array([
                        .object([
                            "anyOf": .array([
                                .object(["kind": .string("genreContains"), "name": .string("Oper")])
                            ])
                        ]),
                        .object(["anyOf": .array([.object(["kind": .string("hasWork")])])]),
                    ])
                ]))

        let library = try await new.launch(songs)
        BackupSettings.replace(in: new.defaults, of: Self.joe, with: settings)
        library.reloadFilter()
        await library.filterBuild?.value
        #expect(library.filter == filter)
        #expect(library.classical.map(\.id) == ["o"])
    }

    // MARK: Edits on the page

    @Test func typedTextOffersContainsBeforeTheGenresThatHoldIt() async throws {
        let filter = ClassicalFilter([[.genre("Opera"), .hasWork]])
        let genres = ["Classical", "Chamber Opera", "Opera", "Pop"]
        #expect(
            filter.terms(in: .genres, narrowing: "", genres: genres)
                == [.genre("Opera"), .genre("Classical"), .genre("Chamber Opera"), .genre("Pop")])
        #expect(
            filter.terms(in: .genres, narrowing: " oper", genres: genres)
                == [.genreContains("oper"), .genreDoesNotContain("oper"), .genre("Opera"), .genre("Chamber Opera")])
        #expect(filter.terms(in: .tags, narrowing: "", genres: genres) == [.hasWork, .hasMovement, .hasComposer])
        #expect(filter.terms(in: .tags, narrowing: "zzz", genres: genres).isEmpty)
    }

    @Test func aGenreInTwoSpellingsIsOneTerm() {
        let songs = [song("a", genre: "opera"), song("b", genre: "Opera"), song("c", genre: "Opera"), song("d")]
        #expect(ClassicalFilter.genres(of: songs) == ["Opera"])
    }

    @Test func aTapAddsJoinsOrRemovesATerm() {
        var conditions: [Condition<Term>] = []
        var joining: Int?
        conditions.toggle(.hasWork, joining: &joining)
        conditions.toggle(.hasComposer, joining: &joining)
        #expect(ClassicalFilter([[.hasWork], [.hasComposer]]).conditions == conditions)

        joining = 1
        conditions.toggle(.genre("Opera"), joining: &joining)
        #expect(ClassicalFilter([[.hasWork], [.hasComposer, .genre("Opera")]]).conditions == conditions)
        #expect(joining == 1)

        // The first condition goes with its last term, and the open condition stays open at its new place.
        conditions.toggle(.hasWork, joining: &joining)
        #expect(ClassicalFilter([[.hasComposer, .genre("Opera")]]).conditions == conditions)
        #expect(joining == 0)

        conditions.remove(term: 1, of: 0, joining: &joining)
        conditions.remove(term: 0, of: 0, joining: &joining)
        #expect(conditions.isEmpty)
        #expect(joining == nil)
    }
}
