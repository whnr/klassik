import Foundation
import Testing

@testable import Klassik

/// The counts of the tagging guide as a `Library` gives them: how many albums have each tag, and which albums lack it.
@MainActor
struct TaggingGuideTests {
    private typealias Device = ClassicalFilterTests.Device
    private typealias Count = TaggingGuide.Count

    /// A track with every tag that the guide names. A test takes away what it needs.
    private static func track(
        _ id: String, album: String, genre: String? = "Classical", composer: String? = "Ludwig van Beethoven",
        work: String? = "Symphony No. 5", movement: Song.Movement? = nil
    ) -> Song {
        var song = LibraryTests.song(id, album: album, genre: genre, work: work, composer: composer)
        song.album = album
        song.movements = movement.map { [$0] }
        return song
    }

    private static func movement(_ number: Int?, name: String = "Allegro", of count: Int? = 2) -> Song.Movement {
        Song.Movement(name: name, number: number, count: count)
    }

    /// The counts after a launch with the songs, with the default filter or the given conditions.
    private func tagCounts(
        _ songs: [Song], _ conditions: [[ClassicalFilter.Term]]? = nil
    ) async throws -> [GuideTag: Count] {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch(songs)
        if let conditions { library.filter = ClassicalFilter(conditions) }
        await library.filterBuild?.value
        return try #require(library.tagCounts)
    }

    // MARK: Which albums count

    private static let mixed = [
        track("a", album: "tagged"), track("b", album: "no work", work: nil),
        track("c", album: "no composer", composer: nil), track("d", album: "pop", genre: "Pop", work: nil),
        track("e", album: "no genre", genre: nil),
    ]

    /// With "has a work" in the filter, Work would always be near all, so only the genre conditions decide.
    @Test func composerAndWorkCountTheAlbumsThatPassTheGenreConditions() async throws {
        let counts = try await tagCounts(Self.mixed)
        #expect(counts[.composer] == Count(tagged: 2, total: 3))
        #expect(counts[.work] == Count(tagged: 2, total: 3))
    }

    @Test func genreCountsEveryAlbumOnTheServer() async throws {
        #expect(try await tagCounts(Self.mixed)[.genre] == Count(tagged: 4, total: 5))
    }

    @Test func withoutAGenreConditionEveryAlbumCounts() async throws {
        for conditions in [[], [[ClassicalFilter.Term.hasWork]]] {
            let counts = try await tagCounts(Self.mixed, conditions)
            #expect(counts[.composer] == Count(tagged: 4, total: 5))
            #expect(counts[.work] == Count(tagged: 3, total: 5))
        }
    }

    /// A condition that joins a genre and "has a work" with "or" reads a tag that the guide counts.
    @Test func aConditionWithAnotherTermIsNoGenreCondition() async throws {
        let counts = try await tagCounts(Self.mixed, [[.genre("Classical"), .hasWork]])
        #expect(counts[.work] == Count(tagged: 3, total: 5))
    }

    @Test func theCountsFollowTheFilter() async throws {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch(Self.mixed)
        library.filter = ClassicalFilter([[.genre("Pop")]])
        await library.filterBuild?.value
        #expect(library.tagCounts?[.work] == Count(tagged: 0, total: 1))
    }

    // MARK: When an album has a tag

    @Test func anAlbumHasATagOnlyWhenEveryTrackHasIt() async throws {
        let songs = [
            Self.track("a1", album: "a"), Self.track("a2", album: "a", work: nil),
            Self.track("b1", album: "b"), Self.track("b2", album: "b", genre: nil),
            Self.track("b3", album: "b", composer: nil),
        ]
        let counts = try await tagCounts(songs)
        #expect(counts[.work] == Count(tagged: 1, total: 2))
        #expect(counts[.genre] == Count(tagged: 1, total: 2))
        #expect(counts[.composer] == Count(tagged: 1, total: 2))
    }

    /// A work in a single track needs no movement tags.
    @Test func theMovementTagsCountOnlyAlbumsWhereAWorkHasSeveralTracks() async throws {
        let songs = [
            Self.track("s1", album: "single", work: "Nocturne No. 1"),
            Self.track("s2", album: "single", work: "Nocturne No. 2"), Self.track("u1", album: "untagged", work: nil),
            Self.track("u2", album: "untagged", work: nil),
            // The encore stands alone, so its missing movement tags do not matter.
            Self.track("f1", album: "full", movement: Self.movement(1)),
            Self.track("f2", album: "full", movement: Self.movement(2)),
            Self.track("f3", album: "full", work: "Encore"), Self.track("n1", album: "none"),
            Self.track("n2", album: "none"),
        ]
        let counts = try await tagCounts(songs)
        #expect(counts[.movementName] == Count(tagged: 1, total: 2))
        #expect(counts[.movementNumber] == Count(tagged: 1, total: 2))
    }

    @Test func aMovementNeedsItsNumberAndTheTotal() async throws {
        func album(_ id: String, _ second: Song.Movement) -> [Song] {
            [
                Self.track("\(id)1", album: id, movement: Self.movement(1)),
                Self.track("\(id)2", album: id, movement: second),
            ]
        }
        let songs =
            album("full", Self.movement(2)) + album("no number", Self.movement(nil))
            + album("no total", Self.movement(2, of: nil)) + album("zero", Self.movement(0, of: 0))
            + album("no name", Self.movement(2, name: ""))
        let counts = try await tagCounts(songs)
        #expect(counts[.movementNumber] == Count(tagged: 2, total: 5))
        #expect(counts[.movementName] == Count(tagged: 4, total: 5))
    }

    // MARK: The albums without a tag

    @Test func eachTagListsTheAlbumsThatItsCountLacks() async throws {
        let device = try Device()
        defer { device.clear() }
        let songs =
            Self.mixed + [
                Self.track("f1", album: "full", movement: Self.movement(1)),
                Self.track("f2", album: "full", movement: Self.movement(2)), Self.track("n1", album: "bare"),
                Self.track("n2", album: "bare", movement: Self.movement(2, of: nil)),
            ]
        let library = try await device.launch(songs)
        await library.filterBuild?.value
        let expected: [GuideTag: [String]] = [
            .composer: ["no composer"], .work: ["no work"], .genre: ["no genre"], .movementName: ["bare"],
            .movementNumber: ["bare"],
        ]
        for tag in GuideTag.allCases {
            let albums = await library.albums(without: tag)
            #expect(albums.map(\.title) == expected[tag], "\(tag)")
            #expect(albums.count == library.tagCounts?[tag]?.lacking, "\(tag)")
        }
    }

    @Test func theAlbumsComeByTitle() async throws {
        let device = try Device()
        defer { device.clear() }
        let songs = ["Brahms 10", "arias", "Brahms 2"].map { Self.track($0, album: $0, work: nil) }
        let library = try await device.launch(songs)
        #expect(await library.albums(without: .work).map(\.title) == ["arias", "Brahms 2", "Brahms 10"])
    }

    /// The server gives one release two albums when its tracks carry two release dates. The count and the filter page
    /// count both, so the list shows both.
    @Test func aReleaseWithTwoServerAlbumsIsTwoLines() async throws {
        let device = try Device()
        defer { device.clear() }
        let songs = [("one", 1), ("two", 2)].map { id, track in
            var song = Self.track(id, album: id, work: nil)
            song.album = "Sonatas"
            song.displayAlbumArtist = "Pia Nissimo"
            song.track = track
            return song
        }
        let library = try await device.launch(songs)
        await library.filterBuild?.value
        #expect(library.tagCounts?[.work] == Count(tagged: 0, total: 2))
        #expect(await library.albums(without: .work).map(\.id) == ["one", "two"])
    }

    /// An album that the filter keeps out has no page, so its line opens nothing and asks for no cover.
    @Test func aLineOutsideTheFilterOpensNothing() async throws {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch([Self.track("a", album: "a", work: nil)])
        let album = try #require(await library.albums(without: .work).first)
        let closed = PageLine.albumToTag(album, in: library.index, favourites: [])
        #expect(closed.destination == .closedAlbum)
        #expect(closed.destination.page == nil)
        #expect(closed.picture == .cover(nil))
        #expect(closed.spokenValue(in: .rich) == closed.factsText)

        library.filter = ClassicalFilter([[.genre("Classical")]])
        await library.filterBuild?.value
        let open = PageLine.albumToTag(album, in: library.index, favourites: [])
        #expect(open.destination == .album("a"))
        #expect(open.picture == .cover(album.tracks.first))
    }

    // MARK: Without a library

    /// Before sign-in and before the first sync the guide shows no counts.
    @Test func withoutMusicThereAreNoCounts() async throws {
        let device = try Device()
        defer { device.clear() }
        let library = Library(cacheURL: device.cache, defaults: device.defaults)
        #expect(library.tagCounts == nil)
        #expect(await library.albums(without: .work).isEmpty)
        let empty = try await device.launch([])
        await empty.filterBuild?.value
        #expect(empty.tagCounts == nil)
    }

    @Test func aSignOutForgetsTheCounts() async throws {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch(Self.mixed)
        await library.filterBuild?.value
        #expect(library.tagCounts != nil)
        library.clear()
        #expect(library.tagCounts == nil)
    }

    @Test func theFullGuideIsThePageOfTheRepository() {
        #expect(
            TaggingGuide.fullGuide.absoluteString == "https://github.com/whnr/klassik/blob/main/docs/tagging.md")
    }
}
