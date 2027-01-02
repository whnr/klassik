import Foundation
import Testing

@testable import Klassik

struct RawTagsTests {
    private func rows(_ song: Song) -> [String] { song.tagRows.map { "\($0.name)=\($0.value)" } }

    @Test func aMovementShowsNameNumberAndCountAsOwnRows() {
        var song = Song(id: "s", title: "Allegro")
        song.movements = [Song.Movement(name: "Allegro", number: 3, count: 3)]
        let rows = rows(song)
        #expect(rows.contains("Movement name=Allegro"))
        #expect(rows.contains("Movement number=3"))
        #expect(rows.contains("Movement count=3"))
        #expect(!rows.contains { $0.contains("of 3") })
    }

    @Test func anAbsentMovementValueIsAnEmptyRowNotADash() {
        var song = Song(id: "s", title: "Allegro")
        song.movements = [Song.Movement(name: "Allegro", number: nil, count: nil)]
        let rows = rows(song)
        #expect(rows.contains("Movement number="))
        #expect(rows.contains("Movement count="))
        #expect(!rows.contains { $0.hasSuffix("=-") })
    }

    @Test func aContributorRoleKeepsTheServersCase() {
        var song = Song(id: "s", title: "T")
        song.contributors = [
            Song.Contributor(role: "conductor", subRole: nil, artist: .init(id: "a", name: "Abbado")),
            Song.Contributor(role: "performer", subRole: "violin", artist: .init(id: "b", name: "Mutter")),
        ]
        let rows = rows(song)
        #expect(rows.contains("conductor=Abbado"))
        #expect(rows.contains("performer/violin=Mutter"))
    }

    @Test func replayGainShowsTheNumberWithoutAUnit() {
        var song = Song(id: "s", title: "T")
        song.replayGain = Song.ReplayGain(trackGain: -6.5, albumGain: nil)
        #expect(rows(song).contains("Track gain (dB)=-6.5"))
    }
}

/// What the Tags page puts above the tracks, and what it leaves in each of them.
struct TagComparisonTests {
    /// The movements of one tagged work on one disc.
    private func movements(_ count: Int) -> [Song] {
        (1...count).map { number in
            Song(
                id: "s\(number)", title: "Op. 67: \(number)", album: "Karajan", track: number, discNumber: 1,
                year: 1963,
                works: [Song.Work(name: "Op. 67")],
                movements: [Song.Movement(name: "M\(number)", number: number, count: count)])
        }
    }

    private func compare(_ songs: [Song], isAlbum: Bool = false) -> TagComparison {
        TagComparison(of: songs, isAlbum: isAlbum)
    }

    private func shared(_ comparison: TagComparison) -> [String] {
        comparison.shared.map { "\($0.tag.name)=\($0.tag.value) (\($0.count))" }
    }

    /// A minus stands before a shared tag that the track lacks.
    private func rows(_ track: TagComparison.Track) -> [String] {
        track.rows.map { "\($0.isMissing ? "-" : "")\($0.tag.name)=\($0.tag.value)" }
    }

    @Test func aTagOfEveryTrackStandsOnceAboveThem() {
        let page = compare(movements(4))
        #expect(
            shared(page) == [
                "Disc=1 (4)", "Album=Karajan (4)", "Year=1963 (4)", "Work=Op. 67 (4)", "Movement count=4 (4)",
            ])
        #expect(page.odd.isEmpty)
        #expect(
            rows(page.tracks[1]) == [
                "Title=Op. 67: 2", "Track=2", "Movement name=M2", "Movement number=2", "ID=s2",
            ])
    }

    @Test func aDifferingTagComesFirstWithTheValueThatTheTrackLacks() {
        var songs = movements(4)
        songs[2].year = 2011
        let page = compare(songs)
        #expect(shared(page).contains("Year=1963 (3)"))
        #expect(page.odd.map(\.id) == [2])
        #expect(page.tracks[2].differing == ["Year"])
        #expect(page.tracks[2].missing.isEmpty)
        #expect(
            rows(page.tracks[2]) == [
                "Year=2011", "-Year=1963", "Title=Op. 67: 3", "Track=3", "Movement name=M3", "Movement number=3",
                "ID=s3",
            ])
    }

    @Test func aMissingTagIsNamedAndKeepsItsEmptyRow() {
        var songs = movements(4)
        songs[0].year = nil
        songs[0].movements = [Song.Movement(name: "M1", number: 1, count: nil)]
        let track = compare(songs).tracks[0]
        #expect(track.differing.isEmpty)
        #expect(track.missing == ["Year", "Movement count"])
        #expect(
            Array(rows(track).prefix(4)) == ["Movement count=", "-Year=1963", "-Movement count=4", "Title=Op. 67: 1"])
    }

    /// A few tracks may lack a shared tag: at most a quarter of them, and at most three.
    @Test(arguments: [(3, 0), (4, 1), (7, 1), (8, 2), (12, 3), (40, 3)])
    func aQuarterOfTheTracksAndAtMostThreeMayLackASharedTag(count: Int, few: Int) {
        var songs = movements(count)
        for index in 0..<few { songs[index].year = nil }
        let within = compare(songs)
        #expect(shared(within).contains("Year=1963 (\(count - few))"))
        #expect(within.odd.count == few)

        songs[few].year = nil
        let beyond = compare(songs)
        #expect(!beyond.shared.contains { $0.tag.name == "Year" })
        #expect(beyond.odd.isEmpty)
        #expect(rows(beyond.tracks[count - 1]).contains("Year=1963"))
    }

    @Test func aRepeatedTagStaysWithEveryTrack() {
        let violin = Song.Contributor(role: "performer", subRole: "violin", artist: .init(id: "a", name: "Mutter"))
        var songs = movements(4)
        for index in songs.indices { songs[index].contributors = [violin] }
        songs[1].contributors = [violin, violin]
        let page = compare(songs)
        #expect(!page.shared.contains { $0.tag.value == "Mutter" })
        #expect(page.tracks.map { track in track.rows.count { $0.tag.value == "Mutter" } } == [1, 2, 1, 1])
        #expect(page.odd.isEmpty)
    }

    @Test func anEmptyValueIsNeverShared() {
        var songs = movements(4)
        for index in songs.indices { songs[index].movements?[0].count = nil }
        let page = compare(songs)
        #expect(!page.shared.contains { $0.tag.value.isEmpty })
        #expect(page.tracks.allSatisfy { rows($0).contains("Movement count=") })
    }

    @Test func aSingleTrackKeepsEveryTag() {
        let songs = movements(1)
        let page = compare(songs)
        #expect(page.shared.isEmpty)
        #expect(page.odd.isEmpty)
        #expect(page.tracks[0].rows.map(\.tag) == songs[0].tagRows)
    }

    @Test func eachDiscHasItsTracksAndIsNoDifference() {
        var songs = movements(8)
        for index in 5..<7 { songs[index].discNumber = 2 }
        songs[7].discNumber = nil
        let page = compare(songs)
        #expect(page.discs.map(\.number) == [1, 2, nil])
        #expect(page.discs.map { $0.tracks.map(\.id) } == [[0, 1, 2, 3, 4], [5, 6], [7]])
        #expect(!page.shared.contains { $0.tag.name == "Disc" })
        #expect(page.odd.isEmpty)
        #expect(rows(page.tracks[5]).contains("Disc=2"))
    }

    /// The name of a movement says enough only under the work that the tracks share.
    @Test func anAlbumNamesATrackOfAnotherWorkByItsTitle() {
        var songs = movements(4)
        songs[3].works = [Song.Work(name: "Egmont")]
        let page = compare(songs, isAlbum: true)
        #expect(page.tracks.map(\.label.name) == ["M1", "M2", "M3", "Op. 67: 4"])
        #expect(page.tracks.map(\.label.number) == ["1", "2", "3", "4"])
        #expect(page.tracks[3].differing.contains("Work"))
        #expect(page.shared.contains { $0.tag.value == WorkIndex.workKey(songs[0]) && $0.count == 3 })
        #expect(page.tracks[3].rows.contains { $0.tag.value == WorkIndex.workKey(songs[3]) && !$0.isMissing })

        songs[3].works = nil
        #expect(compare(songs, isAlbum: true).tracks.map(\.label.name) == songs.map(\.title))
        #expect(compare(songs).tracks[0].label.name == "M1")
    }

    /// A queue can hold one track twice. Each of its rows opens alone.
    @Test func aTrackThatTheQueueHoldsTwiceHasTwoRows() {
        let songs = movements(2)
        #expect(compare(songs + [songs[0]]).tracks.map(\.id) == [0, 1, 2])
    }

    /// 60 tracks with about 180 tags each: the page that made its listener scroll through 10900 lines.
    @Test func aLongRecordingLeavesAFewRowsInEachTrack() {
        var songs = movements(60)
        for index in songs.indices {
            songs[index].contributors = (1...172).map {
                Song.Contributor(role: "performer", subRole: "voice", artist: .init(id: "\($0)", name: "Singer \($0)"))
            }
        }
        #expect(songs.reduce(0) { $0 + $1.tagRows.count } > 10_900)
        let page = compare(songs)
        #expect(page.shared.count == 177)
        #expect(page.tracks.allSatisfy { $0.rows.count == 5 })
    }
}
