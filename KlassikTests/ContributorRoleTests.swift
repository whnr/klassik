import Foundation
import Testing

@testable import Klassik

/// Navidrome sends clean roles. Other OpenSubsonic servers can send the tag with other letter case and with spaces.
@MainActor
struct ContributorRoleTests {
    typealias Role = Song.Contributor.Role

    /// Every contributor carries its role as an odd tag, and the song has no composer text.
    private static func song(_ people: [Song.Contributor], genres: [String] = []) -> Song {
        Song(
            id: "one", title: "Track 1", album: "Album", albumId: "album", track: 1,
            genres: genres.map { Song.Genre(name: $0) }, contributors: people, works: [Song.Work(name: "Symphony")])
    }

    private static let odd = song([
        RolesTests.who("Composer ", "Clara Fixture"), RolesTests.who(" Conductor ", "Carl Fixture"),
        RolesTests.who("PERFORMER ", "Sine Players", " Orchestra "),
    ])

    @Test(arguments: ["conductor", "Conductor", "conductor ", " CONDUCTOR"])
    func letterCaseAndOuterSpacesDoNotChangeARole(tag: String) {
        #expect(RolesTests.who(tag, "Carl Fixture").typedRole == .conductor)
    }

    @Test func everyKnownRoleReadsBackFromItsKey() {
        for role in [Role.composer, .conductor, .arranger, .lyricist, .performer] {
            #expect(Role(tag: role.key) == role)
        }
        #expect(Role(tag: " Director ") == .other("director"))
        #expect(Role(tag: " ") == .other(""))
    }

    @Test func anInstrumentIsTheSubRoleAsTaggedWithoutOuterSpaces() {
        #expect(RolesTests.who("performer", "Eva Bogen", " Viola d'amore ").instrument == "Viola d'amore")
        #expect(RolesTests.who("performer", "Eva Bogen", "  ").instrument == nil)
        #expect(RolesTests.who("performer", "Eva Bogen").instrument == nil)
    }

    // MARK: Every reader finds the same people

    @Test func theLockScreenNamesOddlyTaggedPeople() {
        #expect(Roles.lockScreenNames(of: Self.odd) == Roles.Line.list(["Carl Fixture", "Sine Players"]))
    }

    @Test func theComposerNameReadsAnOddTag() {
        #expect(Self.odd.composerName == "Clara Fixture")
        #expect(WorkIndex(songs: [Self.odd]).composers.map(\.name) == ["Clara Fixture"])
    }

    @Test func theClassicalRuleReadsAnOddComposerTag() {
        #expect(ClassicalFilter.Check(kind: .hasComposer).matches(Self.odd))
        #expect(!ClassicalFilter.Check(kind: .hasComposer).matches(Self.song([RolesTests.who("lyricist", "Lou")])))
    }

    @Test func theNameLinesTheRoleFilterAndThePerformerLineAgree() throws {
        let index = WorkIndex(songs: [Self.odd])
        let recording = try #require(index.composers.first?.works.first?.recordings.first)
        #expect(recording.names.map(\.kind) == [.conductor, .ensemble])
        #expect(recording.names.map(\.label) == ["conductor", "orchestra"])
        #expect(index.roleTags.holds("Carl Fixture", "conductor", on: recording.id))
        #expect(index.roleTags.holds("Sine Players", "orchestra", on: recording.id))
        #expect(index.roleTags.subRoles == ["Orchestra"])
        #expect(index.performer(named: "Carl Fixture")?.roles == [.init(label: "conductor", isAppWord: true)])
        #expect(index.performer(named: "Sine Players")?.roles == [.init(label: "Orchestra", isAppWord: false)])
    }

    // MARK: Spelling

    @Test func theMostCommonSpellingWinsAndATieTakesTheFirstInTextOrder() {
        #expect(Spelling.mostCommon(["Piano": 1, "piano": 2]) == "piano")
        #expect(Spelling.mostCommon(["piano": 2, "Piano": 2, "PIANO": 1]) == "Piano")
        #expect(Spelling.mostCommon([:]) == nil)
    }

    @Test func genresAndSubRolesBreakATieInTheSameWay() {
        var first = Self.song([RolesTests.who("performer", "Anna Probe", "piano")], genres: ["piano"])
        first.displayComposer = "Clara Fixture"
        var second = Self.song([RolesTests.who("performer", "Anna Probe", "Piano")], genres: ["Piano"])
        second.displayComposer = "Clara Fixture"
        second.id = "two"
        second.track = 2
        let index = WorkIndex(songs: [first, second])
        let filters = SearchFilters(index: index)
        #expect(filters.genres(matching: []).map(\.name) == ["Piano"])
        #expect(index.roleTags.subRoles == ["Piano"])
        #expect(index.performer(named: "Anna Probe")?.roles.map(\.label) == ["Piano"])
    }

    // MARK: Role words

    @Test func aRoleWordStartsWithACapitalAndKeepsTheRestAsItIs() {
        #expect(Roles.word("conductor") == "Conductor")
        #expect(Roles.word("viola d'amore") == "Viola d'amore")
        #expect(Roles.word("") == "")
    }
}
