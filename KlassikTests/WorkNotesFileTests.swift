import Foundation
import Testing

@testable import Klassik

/// The notes file of a work: every recording of the work in one file, and its import on the page of the work.
struct WorkNotesFileTests {
    private static let workID = "6ad2b2c5-0b0c-4b1b-9f0e-0c5a3d1e2f40"
    private static let exported = Date(timeIntervalSince1970: 1_795_000_000)

    private static func track(_ number: Int) -> String {
        "1b2c3d4e-0000-4000-8000-0000000000" + (number < 10 ? "0" : "") + "\(number)"
    }

    /// A recording of two movements with the tracks `first` and `first + 1`.
    private static func recording(
        _ key: String, album: String, first: Int, title: String = "Symphony No. 5", musicBrainz: String? = Self.workID
    ) -> Backup.Recording {
        Backup.Recording(
            key: key, work: .init(composer: "Ludwig van Beethoven", title: title, musicBrainz: musicBrainz),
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
    private static let other = recording(
        "seventh", album: "The Nine Symphonies", first: 21, title: "Symphony No. 7",
        musicBrainz: "6ad2b2c5-0b0c-4b1b-9f0e-0c5a3d1e2f41")

    private static let horns = ListeningNote(movement: 1, at: 61, end: 74, text: "Horns")
    private static let faster = ListeningNote(movement: 0, at: 2, text: "Faster here")

    /// The notes file of both recordings, with one note on each, as another person reads it.
    private func file(
        _ recordings: [Backup.Recording] = [Self.kleiber, Self.karajan],
        notes: [String: [ListeningNote]] = ["kleiber": [Self.horns], "karajan": [Self.faster]]
    ) throws -> Backup {
        try Backup.read(
            Backup.notes(of: recordings, notes: notes, exported: Self.exported, app: "0.31.0").encoded())
    }

    private func texts(_ data: DeviceStore.Data, _ key: String) -> [String] {
        (data.notes[key] ?? []).map(\.text).sorted()
    }

    // MARK: Export

    @Test func theFileHoldsEveryRecordingAlsoWithoutNotes() throws {
        let file = try file(notes: ["kleiber": [Self.horns], "seventh": [Self.faster]])
        #expect(file.version == 3)
        #expect(file.scope == .notes)
        #expect(file.recordings?.map(\.key) == ["kleiber", "karajan"])
        #expect(file.recordings?.map(\.noteCount) == [1, 0])
        #expect(file.recordings?.last?.movements.map(\.notes) == [[], []])
    }

    /// The name names the work and no album, also for a work with one recording.
    @Test func theFileIsNamedAfterTheWork() throws {
        #expect(try file().workFilename.hasSuffix("Ludwig van Beethoven – Symphony No. 5"))
        #expect(try file([Self.kleiber]).workFilename.hasSuffix("Ludwig van Beethoven – Symphony No. 5"))

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var transfer = DataFileTransfer()
        try transfer.export(file(), named: file().workFilename, into: folder)
        let shared = try #require(transfer.shared)
        #expect(try shared.deletingPathExtension().lastPathComponent == file().workFilename)
        #expect(try Backup.read(Data(contentsOf: shared)) == file())
    }

    // MARK: Import on the work page

    @Test func eachRecordingGetsItsOwnNotes() throws {
        var data = DeviceStore.Data()
        let here = [Self.candidate(Self.kleiber), Self.candidate(Self.karajan)]
        let report = try file().importNotes(into: &data, work: here, server: here)
        #expect(report == Backup.Report(added: 2))
        #expect(data.notes == ["kleiber": [Self.horns], "karajan": [Self.faster]])
    }

    /// Notes with an ID and notes that a person typed without one: the second import adds nothing.
    @Test(arguments: ["backup-valid-work-notes", "backup-valid-notes", "backup-valid-notes-version-2"])
    func theSameFileTwiceAddsNothing(_ fixture: String) throws {
        let url = try #require(Bundle(for: FixtureToken.self).url(forResource: fixture, withExtension: "yaml"))
        let file = try Backup.read(Data(contentsOf: url))
        let recordings = try #require(file.recordings)
        let count = recordings.reduce(0) { $0 + $1.noteCount }
        let page = [Self.candidate(recordings[0])]
        // Only the first recording is here, so the notes of the other one wait.
        var data = DeviceStore.Data()
        let first = try file.importNotes(into: &data, work: page, server: page)
        #expect(first.added + first.unplaced == count)
        let once = data
        #expect(try file.importNotes(into: &data, work: page, server: page) == Backup.Report(skipped: count))
        #expect(data == once)

        // A sync brings every recording. The waiting notes find their place, and the file still adds nothing.
        let all = recordings.map { Self.candidate($0) }
        Backup.placeUnplaced(in: &data, recordings: all)
        #expect(data.unplaced.isEmpty)
        #expect(try file.importNotes(into: &data, work: all, server: all) == Backup.Report(skipped: count))
        #expect(data.notes.values.joined().count == count)
    }

    @Test func aFileOfOneRecordingImportsOnTheWorkPage() throws {
        var data = DeviceStore.Data()
        let here = [Self.candidate(Self.kleiber), Self.candidate(Self.karajan)]
        let report = try file([Self.karajan]).importNotes(into: &data, work: here, server: here)
        #expect(report == Backup.Report(added: 1))
        #expect(data.notes == ["karajan": [Self.faster]])
    }

    /// An import adds and updates. A note of the device that the file does not hold stays.
    @Test func anImportRemovesNoNote() throws {
        let own = ListeningNote(movement: 0, at: 9, text: "Mine")
        var draft = Self.horns
        draft.text = "Horns, first draft"
        var data = DeviceStore.Data()
        data.notes = ["kleiber": [own, draft], "karajan": [own], "seventh": [own]]
        let here = [Self.candidate(Self.kleiber), Self.candidate(Self.karajan)]
        let report = try file().importNotes(into: &data, work: here, server: here)
        #expect(report == Backup.Report(added: 1, updated: 1))
        #expect(texts(data, "kleiber") == ["Horns", "Mine"])
        #expect(texts(data, "karajan") == ["Faster here", "Mine"])
        #expect(texts(data, "seventh") == ["Mine"])
    }

    @Test func notesOfARecordingThatIsNotHereWaitForTheSync() throws {
        var data = DeviceStore.Data()
        let here = [Self.candidate(Self.kleiber)]
        let report = try file().importNotes(into: &data, work: here, server: here)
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
        _ = try file().importNotes(into: &data, work: here, server: here)
        var changed = Self.faster
        changed.text = "Much faster here"
        changed.movement = 1
        let newer = try file(notes: ["karajan": [changed]])
        #expect(try newer.importNotes(into: &data, work: here, server: here) == Backup.Report(updated: 1))
        #expect(data.unplaced.count == 1)
        #expect(data.unplaced.first?.movements.map { $0.notes?.map(\.text) } == [[], ["Much faster here"]])
        #expect(try newer.importNotes(into: &data, work: here, server: here) == Backup.Report(skipped: 1))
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

        #expect(try newer.importNotes(into: &data, work: here, server: here) == Backup.Report(updated: 1))
        changed.movement = movement
        #expect(data.notes == [key: [changed, Self.horns]])
        #expect(data.unplaced.isEmpty)
        #expect(try newer.importNotes(into: &data, work: here, server: here) == Backup.Report(skipped: 1))
    }

    /// A matched recording can lack a movement of the file. The note waits, with and without a track ID, and a sync
    /// that brings the movement places it.
    @Test(arguments: [Self.track(2), nil] as [String?])
    func aNoteOnAMovementThatIsNotHereWaits(_ track: String?) throws {
        var described = Self.kleiber
        described.movements[1].musicBrainz = track
        let file = try file([described])
        var backup = file
        backup.scope = .device
        var short = Self.candidate(described)
        short.tracks = [Self.track(1)]

        var imported = DeviceStore.Data()
        #expect(
            try file.importNotes(into: &imported, work: [short], server: [short]) == Backup.Report(unplaced: 1))
        var restored = DeviceStore.Data()
        #expect(try backup.restore(into: &restored, recordings: [short]) == Backup.Report(unplaced: 1))
        #expect(try backup.restore(into: &restored, recordings: [short]) == Backup.Report(skipped: 1))
        // The recording is not here at first, and a sync brings it without the movement.
        var synced = DeviceStore.Data()
        #expect(try backup.restore(into: &synced, recordings: []) == Backup.Report(unplaced: 1))

        for var data in [imported, restored, synced] {
            #expect(Backup.placeUnplaced(in: &data, recordings: [short]) == Backup.Report(unplaced: 1))
            #expect(data.notes.isEmpty)
            #expect(data.unplaced.map(\.noteCount) == [1])
            #expect(
                Backup.placeUnplaced(in: &data, recordings: [Self.candidate(described)]) == Backup.Report(added: 1))
            #expect(data.notes == ["kleiber": [Self.horns]])
            #expect(data.unplaced.isEmpty)
        }
    }

    /// None of the recordings is here, but the file names the work of the page.
    @Test func aFileOfThisWorkWithOtherRecordingsWaits() throws {
        var data = DeviceStore.Data()
        let here = [Self.candidate(Self.kleiber)]
        #expect(
            try file([Self.karajan]).importNotes(into: &data, work: here, server: here) == Backup.Report(unplaced: 1))
        // Without MusicBrainz IDs the composer and the title name the work.
        var untagged = Self.karajan
        untagged.work?.musicBrainz = nil
        data = DeviceStore.Data()
        #expect(
            try file([untagged]).importNotes(into: &data, work: here, server: here) == Backup.Report(unplaced: 1))
    }

    @Test func aFileOfAnotherWorkIsRefusedAndChangesNothing() throws {
        var data = DeviceStore.Data()
        data.notes = ["kleiber": [Self.horns]]
        let before = data
        let work = [Self.candidate(Self.kleiber)]
        let error = BackupError.otherWork("Ludwig van Beethoven, Symphony No. 7")
        let foreign = try file([Self.other], notes: ["seventh": [Self.faster]])
        // The recording is on this server, but not on this page.
        #expect(throws: error) {
            try foreign.importNotes(into: &data, work: work, server: work + [Self.candidate(Self.other)])
        }
        #expect(data == before)
        #expect(
            error.localizedDescription
                == "This file holds the notes of another work: Ludwig van Beethoven, Symphony No. 7.")
    }

    /// One title can name two works. Their MusicBrainz IDs tell them apart.
    @Test func twoWorksWithOneTitleAreTwoWorks() throws {
        var data = DeviceStore.Data()
        let page = [Self.candidate(Self.kleiber)]
        let twin = Self.recording(
            "twin", album: "Twin", first: 31, musicBrainz: "6ad2b2c5-0b0c-4b1b-9f0e-0c5a3d1e2f42")
        #expect(throws: BackupError.otherWork("Ludwig van Beethoven, Symphony No. 5")) {
            try file([twin]).importNotes(into: &data, work: page, server: page)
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
    /// recordings names neither. The work page and a restore use one rule.
    @Test(arguments: Self.pairs)
    func twoRecordingsUnderTheSameNamesStayApart(_ recordings: [Backup.Recording]) throws {
        let file = try file(recordings, notes: ["a": [Self.horns], "b": [Self.faster]])
        var here = recordings.reversed().map { Self.candidate($0, id: "here-\($0.key)") }
        here[0].performers = here[0].performers.reversed().map { $0.uppercased() }
        let expected = ["here-a": [Self.horns], "here-b": [Self.faster]]

        var data = DeviceStore.Data()
        #expect(try file.importNotes(into: &data, work: here, server: here) == Backup.Report(added: 2))
        #expect(data.notes == expected)

        var backup = file
        backup.scope = .device
        data = DeviceStore.Data()
        #expect(try backup.restore(into: &data, recordings: here) == Backup.Report(added: 2))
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
        let report = try file.importNotes(into: &data, work: here, server: here)
        #expect(report == Backup.Report(unclear: 1))
        #expect(report.lines == "0 notes added.\n1 note waits: more than one recording here fits.")
        #expect(data.notes.isEmpty)
        #expect(data.unplaced.map(\.key) == ["a"])
        #expect(try file.importNotes(into: &data, work: here, server: here) == Backup.Report(skipped: 1))

        #expect(try file.importNotes(into: &data, recording: here[1]) == Backup.Report(added: 1))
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
        #expect(try file.importNotes(into: &data, work: kleiber, server: kleiber) == Backup.Report(unplaced: 1))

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

    /// At most one recording of a file goes to one recording here. The other one waits, at the import and at every
    /// later sync, also when the sync brings the recording. A restore uses the same rule.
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
            var backup = file
            backup.scope = .device

            var imported = DeviceStore.Data()
            #expect(try file.importNotes(into: &imported, work: here, server: here) == result)
            var restored = DeviceStore.Data()
            #expect(try backup.restore(into: &restored, recordings: here) == result)
            var synced = DeviceStore.Data()
            #expect(try backup.restore(into: &synced, recordings: []) == Backup.Report(unplaced: 2))
            #expect(Backup.placeUnplaced(in: &synced, recordings: here) == result)

            for var data in [imported, restored, synced] {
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
        #expect(try file.importNotes(into: &data, work: here, server: here) == Backup.Report(unplaced: 1))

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
            try file.importNotes(into: &data, work: first, server: first) == Backup.Report(added: 1, unplaced: 1))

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
        #expect(try first.importNotes(into: &data, work: page, server: page) == Backup.Report(unplaced: 1))
        let second = try file([kleiber, boehm], notes: ["b": [Self.faster]])
        #expect(try second.importNotes(into: &data, work: page, server: page) == Backup.Report(unplaced: 1))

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
            #expect(try file.importNotes(into: &data, work: page, server: page) == Backup.Report(unplaced: 1))
        }
        let synced = page + [Self.candidate(Self.untagged("x", year: 1975))]
        #expect(Backup.placeUnplaced(in: &data, recordings: synced) == Backup.Report(added: 2))
        #expect(texts(data, "x") == ["Faster here", "Horns"])
    }

    // MARK: The recording page

    /// An import of several recordings on the page of one would leave out the notes of the others.
    @Test func theRecordingPageSendsAWorkFileToTheWorkPage() throws {
        var data = DeviceStore.Data()
        let here = Self.candidate(Self.kleiber)
        #expect(throws: BackupError.severalRecordings) {
            try file().importNotes(into: &data, recording: here)
        }
        #expect(data == DeviceStore.Data())
        // The work page of a work with one recording writes a file that both pages read.
        #expect(try file([Self.kleiber]).importNotes(into: &data, recording: here) == Backup.Report(added: 1))
    }

    // MARK: The app

    @MainActor
    @Test func theAppExportsAndImportsTheNotesOfAWork() throws {
        let model = AppModel(
            store: CredentialStore(), library: Library(), listener: ListenerData(),
            defaults: UserDefaults(suiteName: "WorkNotesFileTests.\(UUID().uuidString)")!)
        func recording(_ id: String) -> WorkIndex.Recording {
            WorkIndex.Recording(
                id: id, album: "Album \(id)",
                songs: (1...2).map { Song(id: "\(id)-\($0)", title: "Movement \($0)", duration: 300) })
        }
        let work = WorkIndex.Work(
            id: "w", title: "Symphony No. 5", composer: "Ludwig van Beethoven", isTagged: true,
            recordings: [recording("a"), recording("b")])
        #expect(model.notesFile(of: work).recordings?.map(\.key) == ["a", "b"])
        #expect(model.notesFile(of: work).recordings?.map(\.noteCount) == [0, 0])

        let filled = Backup.notes(
            of: work.recordings.map { Backup.Recording($0, of: work) }, notes: ["a": [Self.horns], "b": [Self.faster]],
            exported: Self.exported, app: "0.31.0")
        #expect(try model.importNotes(filled.encoded(), to: work) == Backup.Report(added: 2))
        #expect(model.notesFile(of: work).recordings == filled.recordings)

        // One broken note in the last recording: the whole file is refused, also its good notes.
        var damaged = filled
        damaged.recordings?[0].movements[0].notes = [.init(at: 5, text: "Good")]
        damaged.recordings?[1].movements[0].notes = [.init(at: 5, end: 4, text: "Broken")]
        #expect(throws: BackupError.invalid("recordings.1.movements.0.notes.0.end", .endNotAfterStart)) {
            try model.importNotes(damaged.encoded(), to: work)
        }
        #expect(model.notesFile(of: work).recordings == filled.recordings)
    }
}

private final class FixtureToken {}
