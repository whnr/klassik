import Foundation
import Testing

@testable import Klassik

/// The numbers on the Classical Filter page as a `Library` gives them: the terms of the picker with their albums, the
/// albums that each "or" term adds, and the loss at "has a work".
@MainActor
struct ClassicalFilterCountsTests {
    private typealias Device = ClassicalFilterTests.Device
    private typealias Term = ClassicalFilter.Term

    /// An album of one track.
    private static func album(_ id: String, _ genres: [String] = [], work: String? = nil) -> Song {
        var song = LibraryTests.song(id, album: id, work: work)
        song.genres = genres.map { Song.Genre(name: $0) }
        return song
    }

    private static let songs = [
        album("sonata", ["Classical", "Piano"], work: "Sonata"), album("prelude", ["Classical", "Piano"], work: "P"),
        album("aida", ["Classical > Opera"], work: "Aida"), album("recital", ["Classical", "Piano"]),
        album("jazz", ["Jazz"], work: "Suite"), album("trio", ["Jazz", "Piano"]), album("pop", ["Pop"]),
    ]

    /// Asks the page's question for a filter on the given server library.
    private func choices(
        _ conditions: [[Term]], in scope: ClassicalFilter.Scope = .genres, typed: String = "", joining: Int? = nil,
        songs: [Song] = ClassicalFilterCountsTests.songs
    ) async throws -> [String] {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch(songs)
        library.filter = ClassicalFilter(conditions)
        return try #require(await library.filterChoices(in: scope, narrowing: typed, joining: joining))
            .map { "\($0.term.label) \($0.count)" }
    }

    // MARK: Picker

    /// Without a condition the picker shows the whole server, also what is not classical.
    @Test func thePickerListsTheGenresOfTheWholeServerWithTheirAlbums() async throws {
        #expect(try await choices([]) == ["Piano 4", "Classical 3", "Jazz 2", "Classical > Opera 1", "Pop 1"])
        #expect(try await choices([], in: .tags) == ["has a work 4"])
    }

    /// A new condition narrows, so each term counts the albums that pass it and the filter.
    @Test func theTermsAndCountsNarrowToTheConditions() async throws {
        #expect(try await choices([[.hasWork]]) == ["Classical 2", "Piano 2", "Classical > Opera 1", "Jazz 1"])
        #expect(try await choices([[.genre("Piano")], [.hasWork]]) == ["Piano 2", "Classical 2"])
    }

    /// An open condition widens. A term that no track of the other conditions has is not offered.
    @Test func aTermThatJoinsWithOrCountsTheAlbumsAfterTheTap() async throws {
        #expect(
            try await choices([[.genre("Piano")], [.hasWork]], joining: 0)
                == ["Piano 2", "Classical > Opera 3", "Jazz 3", "Classical 2"])
        #expect(try await choices([[.genre("Pop")]], joining: 0).first == "Pop 1")
    }

    @Test func typedTextOffersContainsBeforeTheGenresThatHoldIt() async throws {
        #expect(
            try await choices([], typed: " CLASS")
                == ["contains CLASS 4", "does not contain CLASS 3", "Classical 3", "Classical > Opera 1"])
        // A text that no genre holds leaves "does not contain" alone. Tags have no typed terms.
        #expect(try await choices([], typed: "zzz") == ["does not contain zzz 7"])
        #expect(try await choices([], in: .tags, typed: "WORK") == ["has a work 4"])
        #expect(try await choices([], in: .tags, typed: "zzz").isEmpty)
    }

    /// The last term of a filter that lets nothing through must stay in the list, so that a tap can remove it.
    @Test func aTermInUseStaysWithoutAnAlbum() async throws {
        #expect(try await choices([[.genre("Pop")], [.hasWork]]) == ["Pop 0"])
        #expect(try await choices([[.genre("Pop")], [.hasWork]], in: .tags) == ["has a work 0"])
    }

    /// The count after a tap must agree with the library after that tap.
    @Test func everyCountAgreesWithTheFilterAfterTheTap() async throws {
        func track(_ id: String, _ album: String, _ genres: [String], work: String? = nil) -> Song {
            var song = LibraryTests.song(id, album: album, work: work)
            song.genres = genres.map { Song.Genre(name: $0) }
            return song
        }
        // Mixed albums: a genre on half of the tracks lets no album in, and two terms can reach the half together.
        let songs =
            Self.songs + [
                track("m1", "mixed", ["Piano"], work: "A"), track("m2", "mixed", ["Jazz"], work: "B"),
                track("m3", "mixed", ["Pop"]), track("h1", "half", ["Piano", "piano"]), track("h2", "half", ["Jazz"]),
            ]
        let filters: [([[Term]], Int?)] = [
            ([], nil), ([[.hasWork]], nil), ([[.genre("Piano")]], 0), ([[.genre("Piano")], [.hasWork]], 0),
            ([[.genreDoesNotContain("Pop")], [.genre("Jazz"), .genre("Piano")]], 1),
        ]
        for (conditions, joining) in filters {
            let device = try Device()
            defer { device.clear() }
            let library = try await device.launch(songs)
            let filter = ClassicalFilter(conditions)
            library.filter = filter
            for scope in ClassicalFilter.Scope.allCases {
                let choices = try #require(await library.filterChoices(in: scope, narrowing: "", joining: joining))
                for choice in choices {
                    var tapped = conditions
                    if conditions.joined().contains(choice.term) {
                        // A term in use shows the albums that pass now.
                    } else if let joining {
                        tapped[joining].append(choice.term)
                    } else {
                        tapped.append([choice.term])
                    }
                    library.filter = ClassicalFilter(tapped)
                    await library.filterBuild?.value
                    #expect(choice.count == library.totals.albums, "\(choice.term.label) after \(filter)")
                    library.filter = filter
                }
            }
        }
    }

    @Test func aGenreInTwoSpellingsIsOneChoice() async throws {
        let songs = [
            Self.album("a", ["opera"]), Self.album("b", ["Opera", "OPERA"]), Self.album("c", ["Opera"]),
            Self.album("d", ["Opera "]),
        ]
        #expect(try await choices([], songs: songs) == ["Opera 4"])
    }

    // MARK: Paragraph

    @Test func eachOrTermShowsTheAlbumsThatItAdds() async throws {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch(Self.songs)
        library.filter = ClassicalFilter([
            [.genre("Classical"), .genre("Piano"), .genre("Jazz")], [.hasWork, .genre("Pop")],
        ])
        await library.filterBuild?.value
        // Classical holds two of the piano albums, so each term counts only what the others of its condition lack.
        // The second condition counts within the first, which holds no Pop.
        #expect(library.filterSteps.added == [.genre("Piano"): 0, .genre("Jazz"): 1, .genre("Pop"): 0])
        library.filter = ClassicalFilter([[.genre("Classical"), .genre("Jazz")]])
        await library.filterBuild?.value
        #expect(library.filterSteps.added == [.genre("Jazz"): 2])
    }

    // MARK: Loss

    /// A library without WORK tags looks empty with the default filter, so the page says why at launch.
    @Test func hasAWorkNamesTheLossWhenItKeepsLessThanHalf() async throws {
        let device = try Device()
        defer { device.clear() }
        let untagged = (1...4).map { Self.album("u\($0)", ["Classical"]) }
        let library = try await device.launch(untagged + [Self.album("tagged", ["Classical"], work: "Sonata")])
        await library.filterBuild?.value
        #expect(library.filterSteps.loss == ClassicalFilter.Loss(kept: 1, before: 5))

        library.filter = ClassicalFilter([[.genreContains("Classical")]])
        await library.filterBuild?.value
        #expect(library.filterSteps.loss == nil)

        // As the first condition it is measured against the whole server.
        library.filter = ClassicalFilter([[.hasWork]])
        await library.filterBuild?.value
        #expect(library.filterSteps.loss == ClassicalFilter.Loss(kept: 1, before: 5))
    }

    @Test func hasAWorkNamesNoLossWhenItKeepsHalf() async throws {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch([
            Self.album("a", ["Classical"], work: "Sonata"), Self.album("b", ["Classical"]),
        ])
        await library.filterBuild?.value
        #expect(library.totals.albums == 1)
        #expect(library.filterSteps.loss == nil)
    }

    @Test func aSignOutForgetsTheCounts() async throws {
        let device = try Device()
        defer { device.clear() }
        let library = try await device.launch([Self.album("a", ["Classical"])])
        await library.filterBuild?.value
        #expect(library.filterSteps.loss != nil)
        library.clear()
        #expect(library.filterSteps == ClassicalFilter.Steps())
        // Nil and not an empty list: the page must not say that no term is left.
        #expect(await library.filterChoices(in: .genres, narrowing: "", joining: nil) == nil)
    }
}
