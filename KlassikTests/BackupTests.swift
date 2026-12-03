import Foundation
import Testing

@testable import Klassik

/// The Klassik data file: a full backup and the notes of one recording, in one versioned JSON format.
struct BackupTests {
    private static let symphony = Backup.Recording(
        key: "mbid:work-5|album-1",
        work: .init(musicBrainz: "work-5", composer: "Ludwig van Beethoven", title: "Symphony No. 5"),
        album: "Kleiber conducts Beethoven", year: 1975, performers: ["Carlos Kleiber", "Wiener Philharmoniker"],
        movements: [
            .init(title: "I. Allegro con brio", musicBrainz: "track-1"),
            .init(title: "II. Andante con moto", musicBrainz: "track-2"),
        ])

    private static let horns = ListeningNote(
        id: UUID(uuidString: "6F1C0000-0000-0000-0000-000000000001")!, movement: 1, at: 61, end: 74, text: "Horns")

    private static let exported = Date(timeIntervalSince1970: 1_795_000_000)

    private static let device: DeviceStore.Data = {
        var data = DeviceStore.Data()
        data.notes[symphony.key] = [horns]
        data.favouriteWorks = ["mbid:work-5"]
        data.recentSearches = [RecentSearch(id: UUID(), text: "Kleiber", conditions: [])]
        return data
    }()

    private static let listener = ServerCredentials(
        url: URL(string: "https://music.example.org")!, username: "listener", password: "secret")

    private func defaults() -> UserDefaults {
        let name = "backup-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func backup(settings: [String: JSONValue] = [:]) -> Backup {
        Backup.device(
            Self.device, settings: settings, listener: Self.listener,
            describe: { $0 == Self.symphony.key ? Self.symphony : Backup.Recording(key: $0) },
            exported: Self.exported, app: "0.30.0")
    }

    private func notesFile() -> Backup {
        Backup.notes(of: Self.symphony, in: Self.device, exported: Self.exported, app: "0.30.0")
    }

    private func json(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func aFullBackupReadsBackAsWritten() throws {
        let file = backup(settings: [AccentFamily.storageKey: .string("warm")])
        #expect(try Backup.read(file.encoded()) == file)
    }

    @Test func aRestoreOnAnEmptyDeviceGivesBackTheListenerData() throws {
        let file = try Backup.read(backup().encoded())
        var restored = DeviceStore.Data()
        let report = file.restore(
            into: &restored, defaults: defaults(),
            recordings: [.init(id: Self.symphony.key, workMusicBrainz: "work-5", album: "", tracks: ["a", "b"])])
        #expect(restored.notes == Self.device.notes)
        #expect(restored.favouriteWorks == Self.device.favouriteWorks)
        #expect(restored.recentSearches == Self.device.recentSearches)
        #expect(report == Backup.Report(added: 1))
    }

    @Test func theFileNamesItsFormatVersionAndDocumentation() throws {
        let object = try json(backup().encoded())
        #expect(object["format"] as? String == "de.whnr.klassik.data")
        #expect(object["version"] as? Int == 1)
        #expect(object["documentation"] as? String == "https://github.com/whnr/klassik/blob/main/docs/backup/README.md")
        #expect(object["exported"] as? String == "2026-11-18T11:06:40Z")
    }

    @Test func aFileOfAnUnknownVersionIsRefused() throws {
        var object = try json(backup().encoded())
        object["version"] = 2
        let newer = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: BackupError.unknownVersion(2)) { try Backup.read(newer) }
    }

    @Test func aFileOfAnotherFormatIsRefused() throws {
        #expect(throws: BackupError.notKlassik) { try Backup.read(Data(#"{"version": 1}"#.utf8)) }
        #expect(throws: BackupError.notKlassik) { try Backup.read(Data("not json".utf8)) }
    }

    /// An older build reads a file of its version that a newer build wrote with an extra section.
    @Test func anUnknownKeyIsIgnored() throws {
        var object = try json(backup().encoded())
        object["lyrics"] = ["text"]
        let file = try Backup.read(JSONSerialization.data(withJSONObject: object))
        #expect(file.notes?.count == 1)
    }

    @Test func aNoteWithNoMatchWaitsUnplacedAndASecondImportAddsNothing() throws {
        let file = notesFile()
        let other = Backup.Candidate(id: "work:Brahms|Symphony No. 1|album-9", album: "Brahms", tracks: ["x"])
        var data = DeviceStore.Data()

        #expect(file.importNotes(into: &data, recordings: [other]) == Backup.Report(unplaced: 1))
        #expect(data.notes.isEmpty)
        #expect(data.unplacedNotes.map(\.id) == [Self.horns.id])
        #expect(data.unplacedNotes.first?.recording == Self.symphony)

        #expect(file.importNotes(into: &data, recordings: [other]) == Backup.Report(skipped: 1))
        #expect(data.unplacedNotes.count == 1)
    }

    @Test func unplacedNotesStayInTheDeviceFile() throws {
        var data = DeviceStore.Data()
        notesFile().importNotes(into: &data, recordings: [])
        let read = try JSONDecoder().decode(DeviceStore.Data.self, from: JSONEncoder().encode(data))
        #expect(read.unplacedNotes == data.unplacedNotes)
    }

    @Test func anUnplacedNoteFindsItsRecordingLater() throws {
        var data = DeviceStore.Data()
        notesFile().importNotes(into: &data, recordings: [])

        let later = Backup.Candidate(id: Self.symphony.key, album: "", tracks: [nil, nil])
        #expect(Backup.placeUnplaced(in: &data, recordings: [later]) == Backup.Report(added: 1))
        #expect(data.unplacedNotes.isEmpty)
        #expect(data.notes[Self.symphony.key] == [Self.horns])
    }

    /// Another server gives the album another ID and may hold other tracks. The MusicBrainz ID of the note's track
    /// finds the movement.
    @Test func aNoteFindsItsTrackOnAnotherServerByMusicBrainzID() throws {
        let elsewhere = Backup.Candidate(
            id: "mbid:work-5|other-album", workMusicBrainz: "work-5", album: "Kleiber", tracks: ["track-2"])
        var data = DeviceStore.Data()

        #expect(notesFile().importNotes(into: &data, recordings: [elsewhere]) == Backup.Report(added: 1))
        #expect(data.notes["mbid:work-5|other-album"]?.first?.movement == 0)
        #expect(data.notes["mbid:work-5|other-album"]?.first?.id == Self.horns.id)
    }

    @Test func aNoteWithTheSameTimeAndTextIsNotAddedTwice() throws {
        var data = DeviceStore.Data()
        var retyped = Self.horns
        retyped.id = UUID()
        data.notes[Self.symphony.key] = [retyped]
        let same = Backup.Candidate(id: Self.symphony.key, album: "", tracks: [nil, nil])

        #expect(notesFile().importNotes(into: &data, recordings: [same]) == Backup.Report(skipped: 1))
        #expect(data.notes[Self.symphony.key] == [retyped])
    }

    @Test func aRestoreReplacesTheSettings() throws {
        let device = defaults()
        device.set("cool", forKey: AccentFamily.storageKey)
        device.set(["play", "queue"], forKey: SwipeSettings.leadingKey)
        device.set("http://cache", forKey: "server.info")
        let file = backup(settings: [
            AccentFamily.storageKey: .string("warm"), CoverWash.strengthKey: .int(2), "server.url": .string("x"),
        ])
        var data = DeviceStore.Data()

        file.restore(into: &data, defaults: device, recordings: [])

        #expect(device.string(forKey: AccentFamily.storageKey) == "warm")
        #expect(device.double(forKey: CoverWash.strengthKey) == 2)
        #expect(device.object(forKey: SwipeSettings.leadingKey) == nil)
        #expect(device.string(forKey: "server.info") == "http://cache")
        #expect(device.object(forKey: "server.url") == nil)
    }

    @Test func settingsTravelAsPlainJSON() throws {
        let device = defaults()
        device.set(false, forKey: PlaybackSession.scrobblesKey)
        device.set(["play", ""], forKey: SwipeSettings.trailingKey)
        device.set(Data(#"{"rules":[]}"#.utf8), forKey: Library.filterKey)
        device.set(1_000_000, forKey: "store.cacheLimit")

        let settings = BackupSettings.read(device)
        #expect(
            settings == [
                PlaybackSession.scrobblesKey: .bool(false),
                SwipeSettings.trailingKey: .array([.string("play"), .string("")]),
                Library.filterKey: .object(["rules": .array([])]),
            ])

        let restored = defaults()
        BackupSettings.replace(in: restored, with: settings)
        #expect(BackupSettings.read(restored) == settings)
    }

    /// A file never holds a password, and a notes file names no server and no user.
    @Test func noFileCarriesCredentials() throws {
        let signedIn = ServerCredentials(
            url: URL(string: "https://listener:hunter2@music.example.org/navidrome")!, username: "listener",
            password: "secret")
        let file = Backup.device(
            Self.device, settings: [:], listener: signedIn, describe: { Backup.Recording(key: $0) },
            exported: Self.exported, app: "0.30.0")
        let text = try #require(String(data: file.encoded(), encoding: .utf8))
        #expect(file.listener == Backup.Listener(server: "https://music.example.org/navidrome", username: "listener"))
        #expect(!text.contains("secret"))
        #expect(!text.contains("hunter2"))

        let notes = notesFile()
        let object = try json(notes.encoded())
        #expect(object["listener"] == nil)
        #expect(object["settings"] == nil)
    }

    /// The export reads the recording description from the library: work, album, performers and track IDs.
    @Test func theLibraryDescribesARecording() throws {
        func song(_ id: String, _ number: Int) -> Song {
            Song(
                id: id, title: "Movement \(number)", album: "Kleiber conducts Beethoven", albumId: "album-1",
                track: number, year: 1975, displayComposer: "Ludwig van Beethoven",
                works: [Song.Work(name: "Symphony No. 5", musicBrainzId: "work-5")],
                movements: [Song.Movement(name: "M\(number)", number: number, count: 2)],
                musicBrainzId: "track-\(number)")
        }
        let index = WorkIndex(songs: [song("s1", 1), song("s2", 2)])

        let recording = index.backupRecording("mbid:work-5|album-1")
        #expect(
            recording.work == .init(musicBrainz: "work-5", composer: "Ludwig van Beethoven", title: "Symphony No. 5"))
        #expect(recording.album == "Kleiber conducts Beethoven")
        #expect(recording.movements.map(\.musicBrainz) == ["track-1", "track-2"])
        #expect(index.backupCandidates.map(\.tracks) == [["track-1", "track-2"]])
        #expect(index.backupRecording("gone") == Backup.Recording(key: "gone"))
    }
}
