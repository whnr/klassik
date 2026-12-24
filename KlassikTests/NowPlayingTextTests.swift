import Foundation
import Testing

@testable import Klassik

struct NowPlayingTextTests {
    private static func text(
        _ song: Song, _ work: WorkIndex.Work, numbering: MovementNumbering = .automatic
    ) -> NowPlayingText {
        let labels = MovementNumbers.labels(of: [song], numbering: numbering)
        return NowPlayingText(song: song, label: labels[0], work: work)
    }

    private func text(_ people: [Song.Contributor], artist: String? = nil) -> NowPlayingText {
        let song = Song(
            id: "one", title: "Symphony: I. Allegro", artist: artist, displayComposer: "Composer",
            contributors: people, works: [.init(name: "Symphony")], movements: [.init(name: "I. Allegro")])
        let work = WorkIndex.Work(
            id: "work", title: "Album", composer: "Another Composer", isTagged: false, recordings: [])
        return Self.text(song, work)
    }

    @Test func conductorAndTaggedOrchestraTakeTheArtistField() {
        let result = text([
            RolesTests.who("conductor", "Carl Fixture"),
            RolesTests.who("performer", "Sine Orchestra", "orchestra"),
            RolesTests.who("performer", "Daniel Keys", "piano"),
            RolesTests.who("producer", "Pat Booth"),
        ])
        #expect(result.title == "I. Allegro")
        #expect(result.artist.contains("Carl Fixture"))
        #expect(result.artist.contains("Sine Orchestra"))
        #expect(!result.artist.contains("Daniel Keys"))
        #expect(!result.artist.contains("Pat Booth"))
        #expect(result.album == "Composer, Symphony")
    }

    @Test func soleTaggedSoloistShowsWithoutGuessingTheArtistTag() {
        let result = text([RolesTests.who("performer", "Daniel Keys", "piano")], artist: "Unsorted Names")
        #expect(result.artist == "Composer, Symphony, Daniel Keys")
        #expect(text([], artist: "Unsorted Names").artist == "Composer, Symphony")
    }

    @Test(arguments: [4, 6])
    func manyNamesShowThreeAndTheRemainingCount(count: Int) {
        let result = text((1...count).map { RolesTests.who("performer", "Player \($0)", "violin") })
        for number in 1...3 { #expect(result.artist.contains("Player \(number)")) }
        for number in 4...count { #expect(!result.artist.contains("Player \(number)")) }
        #expect(result.artist.contains(count == 4 ? "1 other" : "3 others"))
    }

    @Test func namesFollowTheCurrentMovementAndAppearOnce() {
        let one = RolesTests.who("conductor", "Carl Fixture")
        #expect(text([one, one]).artist == "Composer, Symphony, Carl Fixture")
        #expect(text([RolesTests.who("conductor", "Clara Fixture")]).artist == "Composer, Symphony, Clara Fixture")
    }

    @Test func artistFieldNamesComposerThenWorkThenPerformers() {
        let result = text([
            RolesTests.who("conductor", "Carl Fixture"),
            RolesTests.who("performer", "Sine Orchestra", "orchestra"),
        ])
        let composer = result.artist.range(of: "Composer")
        let work = result.artist.range(of: "Symphony")
        let performer = result.artist.range(of: "Carl Fixture")
        #expect(result.artist.hasPrefix("Composer, Symphony, "))
        #expect(composer!.lowerBound < work!.lowerBound)
        #expect(work!.lowerBound < performer!.lowerBound)
        #expect(result.artist.hasSuffix("Sine Orchestra"))
    }

    @Test func albumMovementKeepsItsOwnComposerAndWork() {
        let song = Song(id: "a", title: "Allegro", displayComposer: "Bach", works: [.init(name: "Concerto")])
        let work = WorkIndex.Work(id: "album", title: "Recital", composer: "Mozart", isTagged: false, recordings: [])
        #expect(Self.text(song, work).album == "Bach, Concerto")
    }

    @Test func theMovementNumberStandsBeforeTheName() {
        let song = Song(
            id: "c", title: "Concerto: Adagio", displayComposer: "Bach", works: [.init(name: "Concerto")],
            movements: [.init(name: "Adagio", number: 3, count: 4)])
        let work = WorkIndex.Work(id: "work", title: "Concerto", composer: "Bach", isTagged: true, recordings: [])
        #expect(Self.text(song, work).title == "III. Adagio")
        #expect(Self.text(song, work, numbering: .off).title == "Adagio")
    }

    @Test func albumTrackWithoutWorkTagKeepsItsFullTitle() {
        let song = Song(
            id: "b", title: "Sonata in A: I. Allegro", displayComposer: "Bach", movements: [.init(name: "I. Allegro")])
        let work = WorkIndex.Work(id: "album", title: "Recital", composer: "Bach", isTagged: false, recordings: [])
        let result = Self.text(song, work)
        #expect(result.title == "Sonata in A: I. Allegro")
        #expect(result.album == "Bach")
    }
}
