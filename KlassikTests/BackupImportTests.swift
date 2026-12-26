import Foundation
import Testing

@testable import Klassik

/// A file with several recordings: each finds its own recording at a restore, and Import Notes on a recording page
/// takes the notes of that recording.
struct BackupImportTests {
    private static let workID = "6ad2b2c5-0b0c-4b1b-9f0e-0c5a3d1e2f40"
    private static let exported = Date(timeIntervalSince1970: 1_795_000_000)

    private static func track(_ number: Int) -> String {
        "1b2c3d4e-0000-4000-8000-0000000000" + (number < 10 ? "0" : "") + "\(number)"
    }

    /// A recording of two movements with the tracks `first` and `first + 1`.
    private static func recording(
        _ key: String, album: String, first: Int, musicBrainz: String? = Self.workID
    ) -> Backup.Recording {
        Backup.Recording(
            key: key, work: .init(composer: "Ludwig van Beethoven", title: "Symphony No. 5", musicBrainz: musicBrainz),
            album: album,
            movements: [
                .init(position: 1, title: "I. Allegro con brio", musicBrainz: track(first)),
                .init(position: 2, title: "II. Andante con moto", musicBrainz: track(first + 1)),
            ])
    }

    private static func candidate(_ recording: Backup.Recording, id: String? = nil) -> Backup.Candidate {
        Backup.Candidate(
            id: id ?? recording.key, composer: recording.work?.composer ?? "", title: recording.work?.title ?? "",
            workMusicBrainz: recording.work?.musicBrainz, album: recording.album ?? "", year: recording.year,
            performers: recording.performers ?? [], tracks: recording.movements.map(\.musicBrainz))
    }

    private static let kleiber = recording("kleiber", album: "Kleiber conducts Beethoven", first: 1)
    private static let karajan = recording("karajan", album: "The Nine Symphonies", first: 11)
    private static let horns = ListeningNote(movement: 1, at: 61, end: 74, text: "Horns")
    private static let faster = ListeningNote(movement: 0, at: 2, text: "Faster here")

    /// A backup that describes these recordings, by default with one note on each.
    private func file(
        _ recordings: [Backup.Recording] = [Self.kleiber, Self.karajan],
        notes: [String: [ListeningNote]] = ["kleiber": [Self.horns], "karajan": [Self.faster]]
    ) throws -> Backup {
        let backup = Backup(
            exported: Self.exported, app: "0.31.0", scope: .device,
            listener: .init(server: "https://music.example.org", username: "listener"),
            recordings: recordings.map { $0.filled(with: notes[$0.key] ?? []) })
        return try Backup.read(backup.encoded())
    }

    /// The same recordings in the file that the work page of Klassik 0.31.0 wrote.
    private func workFile(_ recordings: [Backup.Recording], notes: [String: [ListeningNote]]) throws -> Backup {
        var file = try file(recordings, notes: notes)
        (file.scope, file.listener) = (.notes, nil)
        return try Backup.read(file.encoded())
    }

    private func texts(_ data: DeviceStore.Data, _ key: String) -> [String] {
        (data.notes[key] ?? []).map(\.text).sorted()
    }

    // MARK: Restore

    /// Notes with an ID and notes that a person typed without one: the second restore adds nothing.
    @Test(arguments: ["backup-valid-work-notes", "backup-valid-notes", "backup-valid-notes-version-2"])
    func theSameFileTwiceAddsNothing(_ fixture: String) throws {
        let url = try #require(Bundle(for: FixtureToken.self).url(forResource: fixture, withExtension: "yaml"))
        var file = try Backup.read(Data(contentsOf: url))
        file.scope = .device
        let recordings = try #require(file.recordings)
        let count = recordings.reduce(0) { $0 + $1.noteCount }
        let page = [Self.candidate(recordings[0])]
        // Only the first recording is here, so the notes of the other one wait.
        var data = DeviceStore.Data()
        let first = try file.restore(into: &data, recordings: page)
        #expect(first.added + first.unplaced == count)
        let once = data
        #expect(try file.restore(into: &data, recordings: page) == Backup.Report(skipped: count))
        #expect(data == once)

        // A sync brings every recording. The waiting notes find their place, and the file still adds nothing.
        let all = recordings.map { Self.candidate($0) }
        Backup.placeUnplaced(in: &data, recordings: all)
        #expect(data.unplaced.isEmpty)
        #expect(try file.restore(into: &data, recordings: all) == Backup.Report(skipped: count))
        #expect(data.notes.values.joined().count == count)
    }

    /// A restore adds and updates. A note of the device that the file does not hold stays.
    @Test func aRestoreRemovesNoNote() throws {
        let own = ListeningNote(movement: 0, at: 9, text: "Mine")
        var draft = Self.horns
        draft.text = "Horns, first draft"
        var data = DeviceStore.Data()
        data.notes = ["kleiber": [own, draft], "karajan": [own], "seventh": [own]]
        let here = [Self.candidate(Self.kleiber), Self.candidate(Self.karajan)]
        let report = try file().restore(into: &data, recordings: here)
        #expect(report == Backup.Report(added: 1, updated: 1))
        #expect(texts(data, "kleiber") == ["Horns", "Mine"])
        #expect(texts(data, "karajan") == ["Faster here", "Mine"])
        #expect(texts(data, "seventh") == ["Mine"])
    }

    @Test func notesOfARecordingThatIsNotHereWaitForTheSync() throws {
        var data = DeviceStore.Data()
        let here = [Self.candidate(Self.kleiber)]
        let report = try file().restore(into: &data, recordings: here)
        #expect(report == Backup.Report(added: 1, unplaced: 1))
        #expect(data.unplaced.map(\.key) == ["karajan"])

        let synced = here + [Self.candidate(Self.karajan, id: "new-id")]
        #expect(Backup.placeUnplaced(in: &data, recordings: synced) == Backup.Report(added: 1))
        #expect(data.notes["new-id"] == [Self.faster])
        #expect(data.unplaced.isEmpty)
    }

    /// A note that waits takes the text of a newer file, as a note on the device does.
    @Test func aChangedNoteThatWaitsIsUpdated() throws {
        var data = DeviceStore.Data()
        let here = [Self.candidate(Self.kleiber)]
        _ = try file().restore(into: &data, recordings: here)
        var changed = Self.faster
        changed.text = "Much faster here"
        changed.movement = 1
        let newer = try file(notes: ["karajan": [changed]])
        #expect(try newer.restore(into: &data, recordings: here) == Backup.Report(updated: 1))
        #expect(data.unplaced.count == 1)
        #expect(data.unplaced.first?.movements.map { $0.notes?.map(\.text) } == [[], ["Much faster here"]])
        #expect(try newer.restore(into: &data, recordings: here) == Backup.Report(skipped: 1))
    }

    /// The recording left the server, but its note is still on the device. The note takes the content of the file in
    /// place. The file of another server numbers the movements of its own recording, so only the file of the same
    /// recording moves the note.
    @Test(arguments: ["karajan": 1, "former-id": 0])
    func aChangedNoteWhoseRecordingLeftIsUpdatedInPlace(_ key: String, movement: Int) throws {
        var changed = Self.faster
        (changed.at, changed.end, changed.text, changed.movement) = (3, 8, "Much faster here", 1)
        let newer = try file(notes: ["karajan": [changed]])
        let here = [Self.candidate(Self.kleiber)]
        var data = DeviceStore.Data()
        data.notes = [key: [Self.faster, Self.horns]]

        #expect(try newer.restore(into: &data, recordings: here) == Backup.Report(updated: 1))
        changed.movement = movement
        #expect(data.notes == [key: [changed, Self.horns]])
        #expect(data.unplaced.isEmpty)
        #expect(try newer.restore(into: &data, recordings: here) == Backup.Report(skipped: 1))
    }

    /// A matched recording can lack a movement of the file. The note waits, with and without a track ID, and a sync
    /// that brings the movement places it.
    @Test(arguments: [Self.track(2), nil] as [String?])
    func aNoteOnAMovementThatIsNotHereWaits(_ track: String?) throws {
        var described = Self.kleiber
        described.movements[1].musicBrainz = track
        let file = try file([described])
        var short = Self.candidate(described)
        short.tracks = [Self.track(1)]

        var restored = DeviceStore.Data()
        #expect(try file.restore(into: &restored, recordings: [short]) == Backup.Report(unplaced: 1))
        #expect(try file.restore(into: &restored, recordings: [short]) == Backup.Report(skipped: 1))
        // The recording is not here at first, and a sync brings it without the movement.
        var synced = DeviceStore.Data()
        #expect(try file.restore(into: &synced, recordings: []) == Backup.Report(unplaced: 1))

        for var data in [restored, synced] {
            #expect(Backup.placeUnplaced(in: &data, recordings: [short]) == Backup.Report(unplaced: 1))
            #expect(data.notes.isEmpty)
            #expect(data.unplaced.map(\.noteCount) == [1])
            #expect(
                Backup.placeUnplaced(in: &data, recordings: [Self.candidate(described)]) == Backup.Report(added: 1))
            #expect(data.notes == ["kleiber": [Self.horns]])
            #expect(data.unplaced.isEmpty)
        }
    }

    // MARK: Two recordings under the same names

    /// A recording without MusicBrainz IDs on an album named after the work, as another server describes it.
    private static func untagged(_ key: String, performers: [String]? = nil, year: Int? = nil) -> Backup.Recording {
        var untagged = recording(key, album: "Symphony No. 5", first: 1, musicBrainz: nil)
        for index in untagged.movements.indices { untagged.movements[index].musicBrainz = nil }
        untagged.performers = performers
        untagged.year = year
        return untagged
    }

    private static let vienna = "Wiener Philharmoniker"

    private static let pairs: [[Backup.Recording]] = [
        [untagged("a", performers: ["Carlos Kleiber", vienna]), untagged("b", performers: ["Karl Böhm", vienna])],
        [untagged("a", year: 1975), untagged("b", year: 1963)],
        [
            untagged("a", performers: ["Karl Böhm", vienna], year: 1975),
            untagged("b", performers: ["Karl Böhm", vienna], year: 1963),
        ],
    ]

    /// The performers or the year name the recording, whatever the order on the server. One orchestra on both
    /// recordings names neither.
    @Test(arguments: Self.pairs)
    func twoRecordingsUnderTheSameNamesStayApart(_ recordings: [Backup.Recording]) throws {
        let file = try file(recordings, notes: ["a": [Self.horns], "b": [Self.faster]])
        var here = recordings.reversed().map { Self.candidate($0, id: "here-\($0.key)") }
        here[0].performers = here[0].performers.reversed().map { $0.uppercased() }
        let expected = ["here-a": [Self.horns], "here-b": [Self.faster]]

        var data = DeviceStore.Data()
        #expect(try file.restore(into: &data, recordings: here) == Backup.Report(added: 2))
        #expect(data.notes == expected)
    }

    /// Nothing in the file names one of the two recordings, so the note waits and the result says why. The listener
    /// then picks the recording, and no old copy of the note waits on.
    @Test func aNoteThatFitsTwoRecordingsWaits() throws {
        let file = try file([Self.untagged("a")], notes: ["a": [Self.horns]])
        let here = [
            Self.candidate(Self.untagged("x", performers: ["Carlos Kleiber"], year: 1975)),
            Self.candidate(Self.untagged("y", performers: ["Karl Böhm"], year: 1963)),
        ]
        var data = DeviceStore.Data()
        let report = try file.restore(into: &data, recordings: here)
        #expect(report == Backup.Report(unclear: 1))
        #expect(report.lines == "0 notes added.\n1 note waits: more than one recording here fits.")
        #expect(data.notes.isEmpty)
        #expect(data.unplaced.map(\.key) == ["a"])
        #expect(try file.restore(into: &data, recordings: here) == Backup.Report(skipped: 1))

        let notes = try workFile([Self.untagged("a")], notes: ["a": [Self.horns]])
        #expect(try notes.importNotes(into: &data, recording: here[1]) == Backup.Report(added: 1))
        #expect(data.notes == ["y": [Self.horns]])
        #expect(data.unplaced.isEmpty)
    }

    /// Only one of two recordings under the same names is here. The notes of the other one wait for it. A reissue
    /// with another year is still the same recording.
    @Test func theOnlyRecordingUnderTheNamesCanBeAnotherOne() throws {
        let boehm = Self.untagged("a", performers: ["Karl Böhm"], year: 1963)
        let file = try file([boehm], notes: ["a": [Self.horns]])
        let kleiber = [Self.candidate(Self.untagged("x", performers: ["Carlos Kleiber"], year: 1975))]
        var data = DeviceStore.Data()
        #expect(try file.restore(into: &data, recordings: kleiber) == Backup.Report(unplaced: 1))

        let reissue = kleiber + [Self.candidate(Self.untagged("y", performers: ["Karl Böhm"], year: 1995))]
        #expect(Backup.placeUnplaced(in: &data, recordings: reissue) == Backup.Report(added: 1))
        #expect(data.notes == ["y": [Self.horns]])
    }

    /// Two recordings of a file that both fit the one recording here by name, and the one that it is. Nil when the
    /// performers and the years do not tell.
    struct Rivals: Sendable {
        var a: Backup.Recording
        var b: Backup.Recording
        var here: Backup.Recording
        var winner: String?
    }

    private static let rivals: [Rivals] = [
        // Only one of them has the performers of the recording here. A year is missing, or both are equal.
        Rivals(
            a: untagged("a", performers: ["Carlos Kleiber"]), b: untagged("b", performers: ["Karl Böhm"]),
            here: untagged("x", performers: ["Karl Böhm"], year: 1975), winner: "b"),
        Rivals(
            a: untagged("a", performers: ["Carlos Kleiber"], year: 1975),
            b: untagged("b", performers: ["Karl Böhm"], year: 1975),
            here: untagged("x", performers: ["Carlos Kleiber"], year: 1975), winner: "a"),
        Rivals(a: untagged("a", year: 1975), b: untagged("b"), here: untagged("x", year: 1975), winner: "a"),
        Rivals(a: untagged("a"), b: untagged("b"), here: untagged("x", year: 1975), winner: nil),
        // The recording ID names it, whatever the names say about the other one.
        Rivals(
            a: untagged("x"), b: untagged("b", performers: ["Karl Böhm"], year: 1975),
            here: untagged("x", performers: ["Karl Böhm"], year: 1975), winner: "x"),
    ]

    /// At most one recording of a file goes to one recording here. The other one waits, at the restore and at every
    /// later sync, also when the sync brings the recording.
    @Test(arguments: Self.rivals)
    func twoRecordingsOfAFileNeverShareOneHere(_ rivals: Rivals) throws {
        let recordings = [rivals.a, rivals.b]
        let notes = [rivals.a.key: [Self.horns], rivals.b.key: [Self.faster]]
        let here = [Self.candidate(rivals.here)]
        let placed = rivals.winner.flatMap { notes[$0] }.map { ["x": $0] } ?? [:]
        let waiting = recordings.map(\.key).filter { $0 != rivals.winner }
        let result = Backup.Report(added: 2 - waiting.count, unplaced: waiting.count)
        for order in [recordings, recordings.reversed()] {
            let file = try file(order, notes: notes)
            var restored = DeviceStore.Data()
            #expect(try file.restore(into: &restored, recordings: here) == result)
            var synced = DeviceStore.Data()
            #expect(try file.restore(into: &synced, recordings: []) == Backup.Report(unplaced: 2))
            #expect(Backup.placeUnplaced(in: &synced, recordings: here) == result)

            for var data in [restored, synced] {
                // The next sync reads the device file again.
                data = try JSONDecoder().decode(DeviceStore.Data.self, from: JSONEncoder().encode(data))
                #expect(
                    Backup.placeUnplaced(in: &data, recordings: here) == Backup.Report(unplaced: waiting.count))
                #expect(data.notes == placed)
                #expect(data.unplaced.map(\.key).sorted() == waiting)
            }
        }
    }

    /// The full backup of a device, as the next device reads it.
    private func backup(of data: DeviceStore.Data, describe: (String) -> Backup.Recording) throws -> Backup {
        let file = Backup.device(
            data, settings: [:],
            listener: ServerCredentials(
                url: URL(string: "https://music.example.org")!, username: "listener", password: "secret"),
            describe: describe, exported: Self.exported, app: "0.31.0")
        return try Backup.read(file.encoded())
    }

    /// The file lists the recording that is here without a note. The notes of the other one still wait.
    @Test func aRecordingWithoutNotesKeepsItsPlace() throws {
        let kleiber = Self.untagged("a", performers: ["Carlos Kleiber"])
        let boehm = Self.untagged("b", performers: ["Karl Böhm"])
        let file = try file([kleiber, boehm], notes: ["b": [Self.horns]])
        let here = [Self.candidate(Self.untagged("x", performers: ["Carlos Kleiber"], year: 1975))]
        var data = DeviceStore.Data()
        #expect(try file.restore(into: &data, recordings: here) == Backup.Report(unplaced: 1))

        // The backup of this device tells the next one the same.
        let next = try backup(of: data) { Backup.Recording(key: $0, movements: []) }
        #expect(next.recordings?.map(\.key) == ["b", "a"])
        var restored = DeviceStore.Data()
        #expect(try next.restore(into: &restored, recordings: here) == Backup.Report(unplaced: 1))
        #expect(Backup.placeUnplaced(in: &restored, recordings: here) == Backup.Report(unplaced: 1))

        let synced = here + [Self.candidate(Self.untagged("y", performers: ["Karl Böhm"]))]
        #expect(Backup.placeUnplaced(in: &restored, recordings: synced) == Backup.Report(added: 1))
        #expect(restored.notes == ["y": [Self.horns]])
        #expect(restored.unplacedRivals == nil)
    }

    /// The recording `a` of the file is the recording here. The two have the same tags, or one has no year.
    private static let describedRivals: [Rivals] = [
        Rivals(
            a: untagged("a", performers: ["Carlos Kleiber"], year: 1975),
            b: untagged("b", performers: ["Karl Böhm"], year: 1975),
            here: untagged("x", performers: ["Carlos Kleiber"], year: 1975)),
        Rivals(
            a: untagged("a", performers: ["Carlos Kleiber"], year: 1975),
            b: untagged("b", performers: ["Karl Böhm"]), here: untagged("x", performers: ["Carlos Kleiber"])),
        Rivals(a: untagged("a", year: 1975), b: untagged("b", year: 1963), here: untagged("x", year: 1975)),
    ]

    /// The recording `a` of a file is the recording here, so the backup describes it once, with its notes. A second
    /// description would block these notes on every server that gives the recording another ID.
    @Test(arguments: Self.describedRivals)
    func aRestoreOnAnotherServerPlacesTheNotesOfTheRecordingHere(_ rivals: Rivals) throws {
        func here(_ id: String) -> Backup.Recording {
            var recording = rivals.here
            recording.key = id
            return recording
        }
        let file = try file([rivals.a, rivals.b], notes: ["a": [Self.horns], "b": [Self.faster]])
        var data = DeviceStore.Data()
        data.notes = ["x": [ListeningNote(movement: 0, at: 9, text: "Mine")]]
        let first = [Self.candidate(here("x"))]
        #expect(
            try file.restore(into: &data, recordings: first) == Backup.Report(added: 1, unplaced: 1))

        // The second server proves that the first restore stored nothing that blocks the next one.
        var from = "x"
        for id in ["second", "third"] {
            let backup = try backup(of: data, describe: here)
            #expect(backup.recordings?.map(\.key) == [from, "b"])
            let server = [Self.candidate(here(id))]
            data = DeviceStore.Data()
            #expect(try backup.restore(into: &data, recordings: server) == Backup.Report(added: 2, unplaced: 1))
            #expect(Backup.placeUnplaced(in: &data, recordings: server) == Backup.Report(unplaced: 1))
            #expect(Set(data.notes.keys) == [id])
            #expect(texts(data, id) == ["Horns", "Mine"])
            #expect(data.unplaced.map(\.key) == ["b"])
            from = id
        }

        let synced = [Self.candidate(here("third")), Self.candidate(rivals.b, id: "y")]
        #expect(Backup.placeUnplaced(in: &data, recordings: synced) == Backup.Report(added: 1))
        #expect(data.notes["y"] == [Self.faster])
        #expect(texts(data, "third") == ["Horns", "Mine"])
    }

    /// The notes of one recording wait from one file. Another file lists that recording without notes, beside `b`.
    @Test func aBackupKeepsWaitingNotesApartFromTheRivalsOfAnotherFile() throws {
        let kleiber = Self.untagged("a", performers: ["Carlos Kleiber"], year: 1975)
        let boehm = Self.untagged("b", performers: ["Karl Böhm"], year: 1975)
        var same = kleiber
        same.key = "c"
        let page = [Self.candidate(Self.kleiber)]
        var data = DeviceStore.Data()
        let first = try file([same], notes: ["c": [Self.horns]])
        #expect(try first.restore(into: &data, recordings: page) == Backup.Report(unplaced: 1))
        let second = try file([kleiber, boehm], notes: ["b": [Self.faster]])
        #expect(try second.restore(into: &data, recordings: page) == Backup.Report(unplaced: 1))

        var restored = DeviceStore.Data()
        let backup = try backup(of: data) { Backup.Recording(key: $0, movements: []) }
        #expect(try backup.restore(into: &restored, recordings: page) == Backup.Report(unplaced: 2))
        let synced = page + [Self.candidate(kleiber, id: "x")]
        for var data in [data, restored] {
            #expect(Backup.placeUnplaced(in: &data, recordings: synced) == Backup.Report(added: 1, unplaced: 1))
            #expect(data.notes == ["x": [Self.horns]])
            #expect(data.unplaced.map(\.key) == ["b"])
        }
    }

    /// Two people describe one recording, each in a file of their own. Both notes belong on it.
    @Test func recordingsOfTwoFilesCanBeTheSameOne() throws {
        var data = DeviceStore.Data()
        let page = [Self.candidate(Self.kleiber)]
        for (key, note) in [("a", Self.horns), ("b", Self.faster)] {
            let file = try file([Self.untagged(key, year: 1975)], notes: [key: [note]])
            #expect(try file.restore(into: &data, recordings: page) == Backup.Report(unplaced: 1))
        }
        let synced = page + [Self.candidate(Self.untagged("x", year: 1975))]
        #expect(Backup.placeUnplaced(in: &data, recordings: synced) == Backup.Report(added: 2))
        #expect(texts(data, "x") == ["Faster here", "Horns"])
    }

    // MARK: Import Notes of a file with several recordings

    /// Klassik 0.31.0 wrote one file for a whole work. A recording page takes the notes of its own recording and leaves
    /// the others out.
    @Test func theRecordingPageTakesItsOwnNotesOfAWorkFile() throws {
        let file = try workFile(
            [Self.kleiber, Self.karajan], notes: ["kleiber": [Self.horns], "karajan": [Self.faster]])
        for (recording, note) in [(Self.kleiber, Self.horns), (Self.karajan, Self.faster)] {
            var data = DeviceStore.Data()
            // Another server gives the recording another ID, so its tracks name it.
            let here = Self.candidate(recording, id: "here")
            #expect(try file.importNotes(into: &data, recording: here) == Backup.Report(added: 1))
            #expect(data.notes == ["here": [note]])
            #expect(data.unplaced.isEmpty)
            #expect(try file.importNotes(into: &data, recording: here) == Backup.Report(skipped: 1))
        }
    }

    /// Two recordings of the file can have the names of the page. Only a clear one gives its notes.
    @Test(arguments: Self.rivals)
    func aWorkFileGivesOnlyTheNotesOfTheClearRecording(_ rivals: Rivals) throws {
        let notes = [rivals.a.key: [Self.horns], rivals.b.key: [Self.faster]]
        let file = try workFile([rivals.a, rivals.b], notes: notes)
        let here = Self.candidate(rivals.here)
        var data = DeviceStore.Data()
        if let winner = rivals.winner {
            #expect(try file.importNotes(into: &data, recording: here) == Backup.Report(added: 1))
            #expect(data.notes["x"] == notes[winner])
        } else {
            #expect(throws: BackupError.otherRecording(rivals.a.name)) {
                try file.importNotes(into: &data, recording: here)
            }
            #expect(data == DeviceStore.Data())
        }
    }

    /// The one recording of the file with the names of the page has other performers and another year.
    @Test func aWorkFileWithoutTheRecordingIsRefused() throws {
        let boehm = Self.untagged("a", performers: ["Karl Böhm"], year: 1963)
        let file = try workFile([boehm, Self.karajan], notes: ["a": [Self.horns]])
        let here = Self.candidate(Self.untagged("x", performers: ["Carlos Kleiber"], year: 1975))
        var data = DeviceStore.Data()
        #expect(throws: BackupError.otherRecording(boehm.name)) {
            try file.importNotes(into: &data, recording: here)
        }
        #expect(data == DeviceStore.Data())
    }
}

private final class FixtureToken {}
