import Foundation
import Testing

@testable import Klassik

struct MovementNumbersTests {
    /// The movements of one work, numbered from 1, with the total that the tags give.
    private func movements(_ names: [String], total: Int? = nil) -> [Song.Movement?] {
        names.enumerated().map { Song.Movement(name: $1, number: $0 + 1, count: total ?? names.count) }
    }

    private func numerals(_ names: [String], _ numbering: MovementNumbering = .automatic) -> [String?] {
        MovementNumbers.numerals(of: movements(names), numbering: numbering)
    }

    private static let symphony = ["Allegro non troppo", "Adagio", "Allegretto grazioso", "Allegro con spirito"]

    @Test(
        arguments: [
            (MovementNumbering.off, [nil, nil, nil, nil]),
            (.automatic, ["I", "II", "III", "IV"]),
            (.roman, ["I", "II", "III", "IV"]),
            (.arabic, ["1", "2", "3", "4"]),
        ] as [(MovementNumbering, [String?])])
    func aSymphonyFollowsTheSetting(numbering: MovementNumbering, expected: [String?]) {
        #expect(numerals(Self.symphony, numbering) == expected)
    }

    @Test func automaticChangesToArabicAboveTenMovements() {
        let names = (1...11).map { _ in "Allegro" }
        #expect(numerals(Array(names.prefix(10))).last == "X")
        #expect(numerals(names).first == "1")
        #expect(numerals(names).last == "11")
        #expect(numerals(names, .roman).last == "XI")
    }

    /// The tagged total decides, also when only part of the work is in the library. Without one, the count does.
    @Test func automaticReadsTheMovementTotal() {
        let part = [Song.Movement(name: "Mache dich, mein Herze, rein", number: 65, count: 68)]
        #expect(MovementNumbers.numerals(of: part, numbering: .automatic) == ["65"])
        let untold = (1...11).map { Song.Movement(name: "Allegro", number: $0) }
        #expect(MovementNumbers.numerals(of: untold, numbering: .automatic).last == "11")
        #expect(MovementNumbers.numerals(of: Array(untold.prefix(4)), numbering: .automatic).last == "IV")
    }

    @Test func romanNumeralsFollowTheRules() {
        let numbers = [4, 9, 14, 40, 49, 68, 90, 400, 1994]
        let movements = numbers.map { Song.Movement(name: "Aria", number: $0) }
        #expect(
            MovementNumbers.numerals(of: movements, numbering: .roman)
                == ["IV", "IX", "XIV", "XL", "XLIX", "LXVIII", "XC", "CD", "MCMXCIV"])
    }

    /// At least half of the names decide for the whole work, so its rows never mix.
    @Test func aNumberedWorkGetsNoNumbers() {
        #expect(numerals(["Nr. 1, Chor", "Nr. 2, Rezitativ", "Nr. 3, Arie"]) == [nil, nil, nil])
        #expect(numerals(["Nr. 1, Chor", "Nr. 2, Rezitativ", "Sinfonia", "Recap"]) == [nil, nil, nil, nil])
        #expect(numerals(["Nr. 1, Chor", "Sinfonia", "Recap"]) == ["I", "II", "III"])
    }

    @Test(arguments: [
        "III. Allegro", "(III) Allegro", "3a) Aria", "IV – Finale", "IV - Finale", "[2] Andante", "12: Aria",
        "Ib. Cadenza", "XL. Chorus", "No. 1, Chorus", "Nos. 3 & 4", "Nr. 1, Chor", "nr. 12 Arie", "N° 5, Air",
        "Nº 5, Air",
    ])
    func aNameWithItsOwnNumberIsDetected(name: String) {
        #expect(numerals([name]) == [nil])
    }

    @Test(arguments: [
        "I want to be ready", "In the Garden", "Vivace", "Act I, Scene IV", "Var. 3", "Part I", "Lento",
        "Non troppo", "iii. allegro", "No. Vivace", "1812 Overture",
    ])
    func aPlainNameGetsANumber(name: String) {
        #expect(numerals([name]) == ["I"])
    }

    @Test func aMovementWithoutANumberGetsNone() {
        var work = movements(["Aria", "Variatio 1", "Recap"])
        work[2]?.number = nil
        #expect(MovementNumbers.numerals(of: work, numbering: .automatic) == ["I", "II", nil])
        work[1]?.number = 0
        #expect(MovementNumbers.numerals(of: work, numbering: .automatic) == ["I", nil, nil])
    }

    @Test func aTrackWithoutAMovementNameKeepsItsTitle() {
        let work = [Song.Work(name: "Sonata")]
        let songs = [
            Song(id: "a", title: "Sonata: Allegro", works: work),
            Song(id: "b", title: "Sonata: Largo", works: work, movements: [.init(name: "", number: 2, count: 3)]),
            Song(
                id: "c", title: "Sonata: Presto", works: work, movements: [.init(name: "Presto", number: 3, count: 3)]),
        ]
        #expect(
            MovementNumbers.labels(of: songs, numbering: .automatic).map(\.inline)
                == ["Sonata: Allegro", "Sonata: Largo", "III. Presto"])
    }

    /// Without a WORK tag the album is no work, so nothing gets a number.
    @Test func tracksWithoutAWorkGetNoNumber() {
        let songs = [Song(id: "a", title: "Recital: Presto", movements: [.init(name: "Presto", number: 3, count: 3)])]
        #expect(MovementNumbers.labels(of: songs, numbering: .roman) == [MovementLabel(name: "Presto")])
    }

    private func track(_ position: Int, work: String, name: String, number: Int, of total: Int) -> Song {
        var song = WorkIndexTests.song("\(position)", album: "Box", track: position, work: work)
        song.movements = [.init(name: name, number: number, count: total)]
        return song
    }

    /// The album page and the player of an album decide each work by itself.
    @Test func eachWorkOfAnAlbumIsDecidedAlone() throws {
        let index = WorkIndex(songs: [
            track(1, work: "Sonata", name: "Largo", number: 1, of: 2),
            track(2, work: "Sonata", name: "Presto", number: 2, of: 2),
            track(3, work: "Cantata", name: "Nr. 1, Chor", number: 1, of: 2),
            track(4, work: "Cantata", name: "Nr. 2, Arie", number: 2, of: 2),
        ])
        let album = try #require(index.album("Box"))
        #expect(album.showsWorkHeadings)
        #expect(
            album.labels(numbering: .automatic).map(\.inline) == [
                "I. Largo", "II. Presto", "Nr. 1, Chor", "Nr. 2, Arie",
            ])
        // Without work headings an album names each track in full.
        #expect(album.recording.labels(numbering: .automatic).map(\.inline).first == "Track 1")
        let sonata = try #require(index.composers.flatMap(\.works).first { $0.title == "Sonata" })
        #expect(sonata.recordings[0].labels(numbering: .arabic).map(\.inline) == ["1. Largo", "2. Presto"])
    }

    private func album(_ tracks: [Song]) throws -> WorkIndex.Album {
        try #require(WorkIndex(songs: tracks).album("Box"))
    }

    /// A sync can remove or reorder tracks of the playing album. The queue keeps its own list, and the player draws it.
    @Test func thePlayerNamesTheTracksOfTheQueueNotOfTheLibrary() throws {
        let pieces = ["Nocturne", "Waltz", "Polonaise"].enumerated().map { offset, work in
            track(offset + 1, work: work, name: work, number: 1, of: 1)
        }
        let queued = try album(pieces).recording
        let titles = ["Track 1", "Track 2", "Track 3"]

        let shorter = try album(Array(pieces.prefix(1)))
        #expect(!shorter.showsWorkHeadings)
        #expect(queued.rowLabels(on: shorter, numbering: .automatic).map(\.inline) == titles)

        var moved = pieces
        moved[0].track = 3
        moved[2].track = 1
        let reordered = try album(moved)
        #expect(reordered.tracks.map(\.title) == ["Track 3", "Track 2", "Track 1"])
        #expect(queued.rowLabels(on: reordered, numbering: .automatic).map(\.inline) == titles)
    }

    /// Under work headings the page draws the library album, so its rows take their labels from there.
    @Test func rowsUnderWorkHeadingsNameTheTracksOfTheLibrary() throws {
        let tracks = ["Largo", "Presto", "Finale"].enumerated().map { offset, name in
            track(offset + 1, work: "Sonata", name: name, number: offset + 1, of: 3)
        }
        let queued = try album(tracks).recording
        let shorter = try album(Array(tracks.prefix(2)))
        #expect(shorter.showsWorkHeadings)
        #expect(queued.rowLabels(on: shorter, numbering: .automatic).map(\.inline) == ["I. Largo", "II. Presto"])
    }
}
