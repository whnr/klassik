import Foundation
import Testing

@testable import Klassik

private final class BackupFixtureToken {}

/// The example files in `Fixtures/Backup`. The `backup-schema` job of CI runs `cue vet` on the same files against
/// `docs/backup/klassik-data.cue`, so these tests prove that the app's decoder and the schema agree.
private enum BackupFixtures {
    static func urls(_ prefix: String) -> [URL] {
        let bundle = Bundle(for: BackupFixtureToken.self)
        return (bundle.urls(forResourcesWithExtension: "yaml", subdirectory: nil) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func data(_ name: String) throws -> Data {
        let url = try #require(Bundle(for: BackupFixtureToken.self).url(forResource: name, withExtension: "yaml"))
        return try Data(contentsOf: url)
    }
}

/// The Klassik data file: a full backup and the notes of one recording, in one versioned format. The files
/// with several recordings are in `BackupImportTests`.
struct BackupTests {
    private static let workID = "6ad2b2c5-0b0c-4b1b-9f0e-0c5a3d1e2f40"
    private static let firstTrack = "1b2c3d4e-0000-4000-8000-000000000001"
    private static let secondTrack = "1b2c3d4e-0000-4000-8000-000000000002"

    /// The recording of `backup-valid-template.yaml`.
    private static let symphony = Backup.Recording(
        key: "mbid:\(workID)|album-1",
        work: .init(composer: "Ludwig van Beethoven", title: "Symphony No. 5", musicBrainz: workID),
        album: "Kleiber conducts Beethoven", year: 1975, performers: ["Carlos Kleiber", "Wiener Philharmoniker"],
        duration: 1036,
        movements: [
            .init(position: 1, title: "I. Allegro con brio", duration: 447, musicBrainz: firstTrack, notes: []),
            .init(position: 2, title: "II. Andante con moto", duration: 589, musicBrainz: secondTrack, notes: []),
        ])

    /// The symphony as this server holds it.
    private static let here = Backup.Candidate(
        id: symphony.key, composer: "Ludwig van Beethoven", title: "Symphony No. 5", workMusicBrainz: workID,
        album: "Kleiber conducts Beethoven", year: 1975, tracks: [firstTrack, secondTrack])

    private static let horns = ListeningNote(
        id: UUID(uuidString: "6F1C0000-0000-0000-0000-000000000001")!, movement: 1, at: 61, end: 74, text: "Horns")

    private static let exported = Date(timeIntervalSince1970: 1_795_000_000)

    private static let device: DeviceStore.Data = {
        var data = DeviceStore.Data()
        data.notes[symphony.key] = [horns]
        data.favouriteWorks = ["mbid:\(workID)"]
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
            describe: { $0 == Self.symphony.key ? Self.symphony : Backup.Recording(key: $0, movements: []) },
            exported: Self.exported, app: "0.30.0")
    }

    private func notesFile(_ notes: [ListeningNote] = [Self.horns]) -> Backup {
        Backup.notes(of: Self.symphony, notes: notes, exported: Self.exported, app: "0.30.0")
    }

    /// The values of a YAML file, as JSON objects.
    private func json(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: BackupCoding.json(data)) as? [String: Any])
    }

    // MARK: The schema

    @Test func theAppReadsEveryValidExampleOfTheSchema() throws {
        let urls = BackupFixtures.urls("backup-valid-")
        #expect(urls.count >= 3)
        for url in urls {
            #expect(throws: Never.self, "\(url.lastPathComponent)") { try Backup.read(Data(contentsOf: url)) }
        }
    }

    @Test func theAppRefusesEveryInvalidExampleOfTheSchema() throws {
        let urls = BackupFixtures.urls("backup-invalid-")
        #expect(urls.count >= 20)
        for url in urls {
            let data = try Data(contentsOf: url)
            #expect(throws: BackupError.self, "\(url.lastPathComponent)") { try Backup.read(data) }
        }
    }

    /// The refusal names the field as `cue vet` does, so a person can find it in the file.
    @Test func aRefusalNamesTheFieldAndTheRule() throws {
        let cases: [(String, BackupError)] = [
            ("end-before-start", .invalid("recordings.0.movements.1.notes.0.end", .endNotAfterStart)),
            ("note-after-movement", .invalid("recordings.0.movements.1.notes.1.at", .afterMovementEnd)),
            ("position-order", .invalid("recordings.0.movements.1.position", .position(2))),
            ("note-without-text", .invalid("recordings.0.movements.0.notes.0.text", .missing)),
            ("empty-text", .invalid("recordings.0.movements.0.notes.0.text", .blank)),
            ("time-as-text", .invalid("recordings.0.movements.0.notes.0.at", .form)),
            ("two-recordings", .invalid("recordings", .oneRecording)),
            ("notes-with-listener", .invalid("listener", .notInNotesFile)),
            ("device-without-listener", .invalid("listener", .missing)),
            ("setting-type", .invalid("settings.player.scrobbles", .form)),
            ("nested-setting-type", .invalid("settings.player.scrobbles", .form)),
            ("filter-term", .invalid("settings.classicalFilter", .form)),
            ("library-without-version", .invalid("library.version", .missing)),
            ("notes-with-decisions", .invalid("decisions", .notInNotesFile)),
            ("decision-wikidata", .invalid("decisions.composers.0.wikidata", .form)),
            ("decision-blank-name", .invalid("decisions.composers.0.name", .blank)),
            ("decision-without-match", .invalid("decisions.performers.0.wikidata", .missing)),
            ("decision-work-id", .invalid("decisions.works.0.musicBrainz", .notUUID)),
            ("two-recordings-version-2", .invalid("recordings", .oneRecording)),
            ("no-recordings", .invalid("recordings", .noRecordings)),
            ("two-works", .invalid("recordings.1.work", .oneWork)),
            ("recording-without-work", .invalid("recordings.1.work", .oneWork)),
            ("work-notes-damaged", .invalid("recordings.1.movements.0.notes.0.at", .negative)),
            ("version-4", .unknownVersion(4)),
            ("other-format", .notKlassik),
        ]
        for (name, error) in cases {
            let data = try BackupFixtures.data("backup-invalid-\(name)")
            #expect(throws: error, "\(name)") { try Backup.read(data) }
        }
    }

    @Test func refusalsReadAsPlainSentences() {
        let error = BackupError.invalid("recordings.0.movements.1.notes.0.end", .endNotAfterStart)
        #expect(
            error.localizedDescription
                == "The file breaks a rule at recordings.0.movements.1.notes.0.end: the end is not after the start.")
        #expect(BackupError.notKlassik.localizedDescription == "This is not a Klassik notes or backup file.")
    }

    // MARK: Export

    /// A recording without notes exports as a template: every movement, with an empty list of notes to fill in.
    @Test func aRecordingWithoutNotesExportsTheTemplate() throws {
        let written = try json(notesFile([]).encoded()) as NSDictionary
        let template = try json(BackupFixtures.data("backup-valid-template")) as NSDictionary
        #expect(written == template)
    }

    @Test func notesSitOnTheirMovementEarliestFirst() throws {
        let early = ListeningNote(movement: 1, at: 3, text: "Violas")
        let file = try Backup.read(notesFile([Self.horns, early]).encoded())
        let movements = try #require(file.recordings?.first?.movements)
        #expect(movements.map(\.position) == [1, 2])
        #expect(movements[0].notes == [])
        #expect(movements[1].notes?.map(\.text) == ["Violas", "Horns"])
        #expect(movements[1].notes?.last?.id == Self.horns.id)
        #expect(file.listener == nil && file.settings == nil)
    }

    /// The device file may hold a note past the end that the tags now give. The file leaves out that duration, so
    /// that it keeps the rules and reads back.
    @Test func aNotePastTheMovementEndKeepsTheFileValid() throws {
        let late = ListeningNote(movement: 0, at: 450, text: "Coda")
        let file = notesFile([late])
        #expect(file.recordings?.first?.movements[0].duration == nil)
        #expect(file.recordings?.first?.duration == nil)
        #expect(throws: Never.self) { try Backup.read(file.encoded()) }
    }

    // MARK: YAML

    /// A person reads the file top down: what it is, then each movement with its position and title before its notes.
    @Test func theFileIsYAMLInReadingOrder() throws {
        let text = try #require(String(data: notesFile().encoded(), encoding: .utf8))
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.first == "format: de.whnr.klassik.data")
        #expect(lines.contains("scope: notes"))
        #expect(lines.contains { $0.hasSuffix("title: II. Andante con moto") })
        #expect(lines.contains { $0.hasSuffix("text: Horns") })
        let position = try #require(lines.firstIndex { $0.hasSuffix("position: 2") })
        let notes = try #require(lines.lastIndex { $0.hasSuffix("notes:") })
        #expect(position < notes)
        // The date is quoted, so that a reader of older YAML also keeps it as text.
        #expect(lines.contains("exported: '2026-11-18T11:06:40Z'"))
    }

    @Test func aNoteWithLineBreaksReadsBackAsABlock() throws {
        let note = ListeningNote(movement: 1, at: 10, text: "First line\nSecond line")
        let data = try notesFile([note]).encoded()
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("text: |"))
        let read = try Backup.read(data)
        #expect(read.recordings?.first?.movements[1].notes?.first?.text == "First line\nSecond line")
    }

    /// Text with line breaks comes back from export and import as it was, character for character.
    @Test(arguments: [
        "First line\nSecond line", "Ends with a break\n", "Ends with two breaks\n\n", "\nStarts with a break",
        "  Indented first line\nsecond", "Trailing space \nnext", "Windows\r\nbreak", "Tab\tand\nbreak",
        "Line\u{2028}separator\nnext", "Empty line\n\nbetween", "Umlaut ü\n— dash",
    ])
    func multiLineTextRoundTripsExactly(_ text: String) throws {
        let note = ListeningNote(movement: 1, at: 10, text: text)
        let file = try Backup.read(notesFile([note]).encoded())
        var data = DeviceStore.Data()
        #expect(try file.importNotes(into: &data, recording: Self.here) == Backup.Report(added: 1))
        #expect(data.notes[Self.here.id]?.first?.text == text)
    }

    /// A person writes text over several lines as a YAML block, as docs/backup/README.md shows.
    @Test func aHandWrittenBlockKeepsItsLineBreaks() throws {
        let file = try Backup.read(notesYAML("at: 30", "text: |", "  Horns", "  then strings", "end: 45"))
        #expect(file.recordings?.first?.movements[0].notes?.first?.text == "Horns\nthen strings\n")
    }

    /// The schema reads YAML 1.2: `no` is a word and `1:30` is text, not a number. The app reads them the same way.
    @Test func theAppReadsYAMLAsTheSchemaDoes() throws {
        let file = notesYAML("at: 30", "text: no")
        #expect(try Backup.read(file).recordings?.first?.movements[0].notes?.first?.text == "no")
        #expect(throws: BackupError.invalid("recordings.0.movements.0.notes.0.at", .form)) {
            try Backup.read(notesYAML("at: 1:30", "text: Theme"))
        }
    }

    /// A person writes the time of export without quotes; YAML 1.2 keeps it as text, so it reads as RFC 3339.
    @Test func aHandWrittenFileReads() throws {
        let file = try Backup.read(notesYAML("at: 30", "end: 45.5", #"text: "Theme: horns""#))
        let note = try #require(file.recordings?.first?.movements[0].notes?.first)
        #expect(note.at == 30 && note.end == 45.5 && note.text == "Theme: horns" && note.id == nil)
        #expect(file.exported == Self.exported)
    }

    /// JSON is YAML, so a JSON file of the same format reads too.
    @Test func aJSONFileReads() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        encoder.dateEncodingStrategy = .iso8601
        let file = notesFile()
        #expect(try Backup.read(encoder.encode(file)) == file)
    }

    @Test func aFileThatIsNoYAMLIsRefused() {
        #expect(throws: BackupError.notKlassik) { try Backup.read(Data("format: [unclosed".utf8)) }
        #expect(throws: BackupError.notKlassik) { try Backup.read(Data([0xFF, 0xFE, 0x00])) }
        #expect(throws: BackupError.notKlassik) { try Backup.read(Data("<html></html>".utf8)) }
    }

    /// A notes file as a person writes it, with one note of these fields.
    private func notesYAML(_ fields: String...) -> Data {
        let note = fields.joined(separator: "\n" + String(repeating: " ", count: 12))
        return Data(
            """
            format: de.whnr.klassik.data
            version: 1
            schema: https://github.com/whnr/klassik/blob/main/docs/backup/klassik-data.cue
            scope: notes
            exported: 2026-11-18T11:06:40Z
            app: 0.30.0
            recordings:
              - key: album-1
                movements:
                  - position: 1
                    title: Allegro
                    notes:
                      - \(note)
            """.utf8)
    }

    @Test func aFullBackupReadsBackAsWritten() throws {
        let file = backup(settings: [Setting.accent.rawValue: .string("Green")])
        #expect(try Backup.read(file.encoded()) == file)
    }

    /// A person reads the backup as plain YAML: each setting in nested maps, each condition as a map, no list in a
    /// list and no key with dots.
    @Test func theBackupIsPlainNestedYAML() throws {
        let beethoven = RecentSearch.Term(kind: .composer, name: "Ludwig van Beethoven")
        let brahms = RecentSearch.Term(kind: .composer, name: "Johannes Brahms")
        let symphony = RecentSearch.Term(kind: .genre, name: "Symphony")
        var device = Self.device
        device.recentSearches = [RecentSearch(text: "", conditions: [[beethoven, brahms], [symphony]])]
        var row = LibraryRowSetup(kind: .recordings, id: "row-1")
        row.conditions = [[symphony]]
        device.library = LibrarySetup(rows: [row])
        var settings: [String: JSONValue] = [:]
        for (setting, kind) in BackupSettings.all {
            switch kind {
            case .string: settings[setting.rawValue] = .string("album")
            case .bool: settings[setting.rawValue] = .bool(true)
            case .strings: settings[setting.rawValue] = .array([.string("download")])
            case .json: settings[setting.rawValue] = .object(["rules": .array([])])
            }
        }
        let file = Backup.device(
            device, settings: settings, listener: Self.listener, describe: { Backup.Recording(key: $0, movements: []) },
            exported: Self.exported, app: "0.30.0")

        let text = try #require(String(data: file.encoded(), encoding: .utf8))
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(!lines.contains { $0.hasPrefix("- -") })
        #expect(!lines.contains { $0.wholeMatch(of: /[A-Za-z]+(\.[A-Za-z]+)+:.*/) != nil })
        #expect(lines.contains("player:"))
        #expect(lines.contains("closesMP3Gaps: true"))
        #expect(lines.contains("textFallback: album"))
        #expect(lines.contains("classicalFilter:"))
        #expect(lines.filter { $0 == "library:" }.count == 1)
        #expect(lines.filter { $0 == "settings:" }.count == 1)
        #expect(repeatedKeys(text) == [])
        #expect(lines.filter { $0 == "- anyOf:" }.count == 3)
        #expect(try Backup.read(file.encoded()) == file)
    }

    @Test func aLibraryRowWithARoleTermSurvivesABackup() throws {
        var row = LibraryRowSetup(kind: .performers, id: "row-1")
        row.conditions = [[RecentSearch.Term(kind: .role, name: "Piano")]]
        var device = Self.device
        device.library = LibrarySetup(rows: [row])
        let file = Backup.device(
            device, settings: [:], listener: Self.listener, describe: { Backup.Recording(key: $0, movements: []) },
            exported: Self.exported, app: "0.30.0")
        let data = try file.encoded()
        #expect(try #require(String(data: data, encoding: .utf8)).contains("- anyOf:"))
        #expect(try Backup.read(data).library == device.library)
    }

    /// The map keys that repeat the key of the map that holds them, such as `rules:` under `rules:`.
    private func repeatedKeys(_ yaml: String) -> [String] {
        var open: [(indent: Int, key: String)] = []
        var repeated: [String] = []
        for line in yaml.split(separator: "\n") {
            var rest = Substring(line)
            var indent = 0
            while let first = rest.first, first == " " || first == "-" {
                indent += 1
                rest = rest.dropFirst()
            }
            guard let match = rest.prefixMatch(of: /([A-Za-z0-9_]+):/) else { continue }
            let key = String(match.1)
            while let last = open.last, last.indent >= indent { open.removeLast() }
            if open.last?.key == key { repeated.append(key) }
            open.append((indent, key))
        }
        return repeated
    }

    /// Two earlier forms of the settings still read: the stored keys with dots (version 1), and those keys split
    /// into maps, which doubled a level (`settings: settings:`). The older classical rules stay out.
    @Test func earlierFormsOfTheSettingsStillRead() throws {
        let expected: [String: JSONValue] = [
            Setting.textFallback.rawValue: .string("Deutsch"), Setting.scrobbles.rawValue: .bool(false),
        ]
        let version1 = "  settings.textFallback: Deutsch\n  library.filter.rules:\n    rules: []\n"
        let doubled =
            "  settings:\n    textFallback: Deutsch\n" + "  library:\n    filter:\n      rules:\n        rules: []\n"
        let current = "  textFallback: Deutsch\n  classicalFilter:\n    rules: []\n"
        let forms = [
            ("backup-valid-device-version-1", version1), ("backup-valid-device", doubled),
            ("backup-valid-device", current),
        ]
        for (fixture, settings) in forms {
            let text = try #require(String(data: BackupFixtures.data(fixture), encoding: .utf8))
            let head = try #require(text.components(separatedBy: "\nsettings:\n").first)
            let scrobbles = fixture.hasSuffix("1") ? "  player.scrobbles: false\n" : "  player:\n    scrobbles: false\n"
            let file = try Backup.read(Data((head + "\nsettings:\n" + settings + scrobbles).utf8))
            #expect(file.settings?.filter { $0.key != Setting.classicalFilter.rawValue } == expected, "\(settings)")
        }
    }

    /// A backup of version 1 wrote each condition as a bare list of terms and each setting under its stored key with
    /// dots. It still reads, and gives the same data as the file of the current version.
    @Test func aVersion1BackupStillReads() throws {
        let old = try Backup.read(BackupFixtures.data("backup-valid-device-version-1"))
        let current = try Backup.read(BackupFixtures.data("backup-valid-device"))
        #expect(old.version == 1 && current.version == 2)
        #expect(old.recentSearches?.first?.conditions == [[.init(kind: .composer, name: "Ludwig van Beethoven")]])
        #expect(old.library?.rows.first?.conditions == [[.init(kind: .genre, name: "Symphony")]])
        #expect(old.settings?[Setting.scrobbles.rawValue] == .bool(false))
        #expect(old.recentSearches == current.recentSearches)
        #expect(old.library == current.library)
        // Klassik does not convert the classical rules of older versions, so they stay out.
        #expect(old.settings?[Setting.classicalFilter.rawValue] == nil)
        #expect(old.settings == current.settings?.filter { $0.key != Setting.classicalFilter.rawValue })

        var restored = DeviceStore.Data()
        try old.restore(into: &restored, recordings: [])
        #expect(restored.recentSearches == old.recentSearches)
    }

    @Test func theFileNamesItsFormatVersionAndSchema() throws {
        let object = try json(backup().encoded())
        #expect(object["format"] as? String == "de.whnr.klassik.data")
        #expect(object["version"] as? Int == 3)
        #expect(object["schema"] as? String == "https://github.com/whnr/klassik/blob/main/docs/backup/klassik-data.cue")
        #expect(object["exported"] as? String == "2026-11-18T11:06:40Z")
    }

    /// The share sheet sends a file, so the export writes one under the name that the listener sees. Two exports
    /// with one name each get a folder of their own and never overwrite each other.
    @Test func anExportWritesTheFileUnderItsName() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = notesFile()
        let first = try file.write(into: folder)
        let second = try file.write(into: folder)
        // The name follows the app language, so the test compares it with the name that the file gives.
        let ext = try #require(BackupCoding.contentType.preferredFilenameExtension)
        #expect(first.deletingPathExtension().lastPathComponent == file.filename)
        #expect(first.pathExtension == ext)
        #expect(file.filename.hasSuffix("Ludwig van Beethoven – Symphony No. 5 – Kleiber conducts Beethoven"))
        #expect(first != second)
        #expect(try Data(contentsOf: first) == file.encoded())
        #expect(try Backup.read(Data(contentsOf: second)).scope == .notes)
    }

    /// A file that cannot be written opens no share sheet. The alert says why.
    @Test func aFailedExportShowsTheAlert() throws {
        // A plain file in the place of the folder makes the write fail, as a full disk does.
        let blocked = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: blocked)
        defer { try? FileManager.default.removeItem(at: blocked) }
        var transfer = DataFileTransfer()
        transfer.export(notesFile(), into: blocked)
        #expect(transfer.shared == nil)
        #expect(transfer.notice?.title == L("Export Failed"))
        #expect(transfer.notice?.message.isEmpty == false)
    }

    /// The share sheet holds the written file. When it closes, the file and its own folder go.
    @Test func aFinishedShareRemovesTheFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var transfer = DataFileTransfer()
        transfer.export(notesFile(), into: folder)
        let shared = try #require(transfer.shared)
        #expect(FileManager.default.fileExists(atPath: shared.path(percentEncoded: false)))
        #expect(transfer.notice == nil)
        transfer.finishShare()
        #expect(transfer.shared == nil)
        #expect(!FileManager.default.fileExists(atPath: shared.deletingLastPathComponent().path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
    }

    /// A file never holds a password, and a notes file names no server and no user.
    @Test func noFileCarriesCredentials() throws {
        let signedIn = ServerCredentials(
            url: URL(string: "https://listener:hunter2@music.example.org/navidrome")!, username: "listener",
            password: "secret")
        let file = Backup.device(
            Self.device, settings: [:], listener: signedIn, describe: { Backup.Recording(key: $0, movements: []) },
            exported: Self.exported, app: "0.30.0")
        let text = try #require(String(data: file.encoded(), encoding: .utf8))
        #expect(file.listener == Backup.Listener(server: "https://music.example.org/navidrome", username: "listener"))
        #expect(!text.contains("secret"))
        #expect(!text.contains("hunter2"))
        #expect(throws: Never.self) { try Backup.read(file.encoded()) }
    }

    // MARK: Notes import on the recording page

    @Test func aFilledTemplateImportsOntoTheRecording() throws {
        let file = try Backup.read(BackupFixtures.data("backup-valid-notes"))
        var data = DeviceStore.Data()

        let report = try file.importNotes(into: &data, recording: Self.here)

        #expect(report == Backup.Report(added: 3))
        let notes = try #require(data.notes[Self.here.id])
        #expect(notes.filter { $0.movement == 0 }.map(\.text) == ["Four notes, held"])
        #expect(notes.filter { $0.movement == 1 }.map(\.text) == ["Horns", "The last chord"])
        #expect(notes.contains { $0.id == Self.horns.id && $0.end == 74 })
        #expect(try file.importNotes(into: &data, recording: Self.here) == Backup.Report(skipped: 3))
        #expect(data.notes[Self.here.id]?.count == 3)
    }

    /// Another server gives the album another ID and its own track order. The MusicBrainz ID of a movement finds
    /// its track; a movement without one keeps its position.
    @Test func aMovementFindsItsTrackByMusicBrainzID() throws {
        let reordered = Backup.Candidate(
            id: "mbid:\(Self.workID)|other-album", composer: "Beethoven", title: "Symphony 5", album: "Other",
            tracks: [nil, Self.firstTrack])
        var data = DeviceStore.Data()
        let report = try notesFile([ListeningNote(movement: 0, at: 5, text: "Opening")])
            .importNotes(into: &data, recording: reordered)
        #expect(report == Backup.Report(added: 1))
        #expect(data.notes[reordered.id]?.first?.movement == 1)
    }

    @Test func aRecordingMatchesByItsNamesWithoutIDs() throws {
        let untagged = Backup.Candidate(
            id: "work:Beethoven|Symphony No. 5|al-77", composer: "ludwig van beethoven", title: "Symphony No. 5",
            album: "Kleiber Conducts Beethoven", tracks: [nil, nil])
        var data = DeviceStore.Data()
        #expect(try notesFile().importNotes(into: &data, recording: untagged) == Backup.Report(added: 1))
        #expect(data.notes[untagged.id]?.first?.movement == 1)
    }

    @Test func aFileOfAnotherRecordingIsRefused() throws {
        let other = Backup.Candidate(
            id: "work:Brahms|Symphony No. 1|album-9", composer: "Johannes Brahms", title: "Symphony No. 1",
            album: "Brahms", tracks: [nil])
        let name = "Ludwig van Beethoven, Symphony No. 5, Kleiber conducts Beethoven"
        #expect(throws: BackupError.otherRecording(name)) {
            var data = DeviceStore.Data()
            _ = try notesFile().importNotes(into: &data, recording: other)
        }
        #expect(throws: BackupError.wrongScope(.device)) {
            var data = DeviceStore.Data()
            _ = try backup().importNotes(into: &data, recording: Self.here)
        }
        #expect(throws: BackupError.wrongScope(.notes)) {
            var data = DeviceStore.Data()
            try notesFile().restore(into: &data, recordings: [])
        }
    }

    @Test func aNoteOnAMovementThatTheRecordingLacksIsLeftOut() throws {
        let short = Backup.Candidate(
            id: Self.symphony.key, composer: "", title: "", album: "", tracks: [Self.firstTrack])
        var data = DeviceStore.Data()
        let report = try notesFile([Self.horns, ListeningNote(movement: 0, at: 1, text: "Start")])
            .importNotes(into: &data, recording: short)
        #expect(report == Backup.Report(added: 1, dropped: 1))
    }

    @Test func aNoteWithTheSameTimeAndTextIsNotAddedTwice() throws {
        var data = DeviceStore.Data()
        var retyped = Self.horns
        retyped.id = UUID()
        data.notes[Self.symphony.key] = [retyped]
        #expect(try notesFile().importNotes(into: &data, recording: Self.here) == Backup.Report(skipped: 1))
        #expect(data.notes[Self.symphony.key] == [retyped])
    }

    /// The ID names the note. A file with other text or another time for a note of the device updates that note.
    @Test func anImportWithChangedTextUpdatesTheNote() throws {
        var data = DeviceStore.Data()
        let other = ListeningNote(movement: 0, at: 1, text: "Start")
        data.notes[Self.here.id] = [Self.horns, other]
        var changed = Self.horns
        changed.at = 62
        changed.text = "Horns,\nthen the strings"
        let file = try Backup.read(notesFile([changed]).encoded())

        #expect(try file.importNotes(into: &data, recording: Self.here) == Backup.Report(updated: 1))
        #expect(data.notes[Self.here.id] == [changed, other])
        #expect(try file.importNotes(into: &data, recording: Self.here) == Backup.Report(skipped: 1))
    }

    @Test func aRestoreUpdatesANoteWithTheSameID() throws {
        var data = DeviceStore.Data()
        var older = Self.horns
        older.text = "Horns, first draft"
        data.notes[Self.here.id] = [older]
        let report = try Backup.read(backup().encoded()).restore(into: &data, recordings: [Self.here])
        #expect(report == Backup.Report(updated: 1))
        #expect(data.notes[Self.here.id] == [Self.horns])
    }

    // MARK: Full restore

    @Test func aRestoreOnAnEmptyDeviceGivesBackTheListenerData() throws {
        let file = try Backup.read(backup().encoded())
        var restored = DeviceStore.Data()
        let report = try file.restore(into: &restored, recordings: [Self.here])
        #expect(restored.notes == Self.device.notes)
        #expect(restored.favouriteWorks == Self.device.favouriteWorks)
        #expect(restored.recentSearches == Self.device.recentSearches)
        #expect(report == Backup.Report(added: 1))
    }

    @Test func aRecordingWithNoMatchWaitsAndFindsItsPlaceLater() throws {
        let file = try Backup.read(backup().encoded())
        var data = DeviceStore.Data()

        #expect(try file.restore(into: &data, recordings: []) == Backup.Report(unplaced: 1))
        #expect(data.notes.isEmpty)
        #expect(data.unplaced.map(\.key) == [Self.symphony.key])
        #expect(try file.restore(into: &data, recordings: []) == Backup.Report(skipped: 1))
        #expect(data.unplaced.count == 1)

        let read = try JSONDecoder().decode(DeviceStore.Data.self, from: JSONEncoder().encode(data))
        #expect(read.unplaced == data.unplaced)

        #expect(Backup.placeUnplaced(in: &data, recordings: [Self.here]) == Backup.Report(added: 1))
        #expect(data.unplaced.isEmpty)
        #expect(data.notes[Self.here.id] == [Self.horns])
    }

    /// A full backup carries the unplaced recordings on to the next device.
    @Test func unplacedRecordingsTravelInTheBackup() throws {
        var data = DeviceStore.Data()
        try Backup.read(backup().encoded()).restore(into: &data, recordings: [])
        let next = Backup.device(
            data, settings: [:], listener: Self.listener, describe: { Backup.Recording(key: $0, movements: []) },
            exported: Self.exported, app: "0.30.0")
        #expect(next.recordings?.map(\.key) == [Self.symphony.key])
    }

    // MARK: A recording whose tracks sit on two recordings of this server

    private static let thirdTrack = "1b2c3d4e-0000-4000-8000-000000000003"
    private static let fourthTrack = "1b2c3d4e-0000-4000-8000-000000000004"

    /// The backup of a build that groups every track of a work ID: one note on each of the four movements.
    private static let mixed: Backup = {
        let tracks = [firstTrack, secondTrack, thirdTrack, fourthTrack]
        let recording = Backup.Recording(
            key: symphony.key, work: symphony.work, album: symphony.album,
            movements: tracks.enumerated().map { index, track in
                .init(
                    position: index + 1, title: "Track \(index + 1)", musicBrainz: track,
                    notes: [.init(id: UUID(), at: 5, text: "\(index + 1)")])
            })
        return Backup(
            exported: exported, app: "0.30.0", scope: .device, listener: .init(listener), recordings: [recording])
    }()

    /// The work ID groups only the credited tracks: the second and the fourth.
    private static let credited = Backup.Candidate(
        id: symphony.key, composer: "Ludwig van Beethoven", title: "Symphony No. 5", workMusicBrainz: workID,
        album: "Kleiber conducts Beethoven", tracks: [secondTrack, fourthTrack])

    private static let uncredited = Backup.Candidate(
        id: "work:Unknown Composer|Symphony No. 5|album-1", composer: "Unknown Composer", title: "Symphony No. 5",
        workMusicBrainz: workID, album: "Kleiber conducts Beethoven", tracks: [firstTrack, thirdTrack])

    private func texts(_ data: DeviceStore.Data, _ candidate: Backup.Candidate) -> [Int: [String]] {
        Dictionary(grouping: data.notes[candidate.id] ?? [], by: \.movement).mapValues { $0.map(\.text) }
    }

    /// The second restore finds every note at its place and must not pull one back.
    @Test func aRestorePutsEachNoteOnTheRecordingOfItsTrack() throws {
        var data = DeviceStore.Data()
        let recordings = [Self.credited, Self.uncredited]
        for expected in [Backup.Report(added: 4), Backup.Report(skipped: 4)] {
            #expect(try Self.mixed.restore(into: &data, recordings: recordings) == expected)
            #expect(texts(data, Self.uncredited) == [0: ["1"], 1: ["3"]])
            #expect(texts(data, Self.credited) == [0: ["2"], 1: ["4"]])
        }
    }

    /// A compilation can hold the same track. The album of the matched recording wins over the order of the list.
    @Test func aRestorePrefersTheTrackOnTheSameAlbum() throws {
        let compilation = Backup.Candidate(
            id: "work:Unknown Composer|Symphony No. 5|hits", composer: "Unknown Composer", title: "Symphony No. 5",
            album: "Hits", tracks: [Self.firstTrack])
        var data = DeviceStore.Data()
        _ = try Self.mixed.restore(into: &data, recordings: [compilation, Self.credited, Self.uncredited])
        #expect(data.notes[compilation.id] == nil)
        #expect(texts(data, Self.uncredited) == [0: ["1"], 1: ["3"]])
    }

    /// A position must not put a note on a track with another ID, and the note must not get lost.
    @Test func aNoteWaitsUntilTheServerHoldsItsTrack() throws {
        var data = DeviceStore.Data()
        let report = try Self.mixed.restore(into: &data, recordings: [Self.credited])
        #expect(report == Backup.Report(added: 2, unplaced: 2))
        #expect(texts(data, Self.credited) == [0: ["2"], 1: ["4"]])

        let recordings = [Self.credited, Self.uncredited]
        #expect(Backup.placeUnplaced(in: &data, recordings: recordings) == Backup.Report(added: 2))
        #expect(texts(data, Self.uncredited) == [0: ["1"], 1: ["3"]])
        #expect(data.unplaced.isEmpty)
    }

    /// Import Notes fills one recording, so a note on a track of another recording stays out.
    @Test func aNotesFileLeavesOutTheTracksOfAnotherRecording() throws {
        var file = Self.mixed
        file.scope = .notes
        file.listener = nil
        var data = DeviceStore.Data()
        let report = try file.importNotes(into: &data, recording: Self.credited)
        #expect(report == Backup.Report(added: 2, dropped: 2))
        #expect(texts(data, Self.credited) == [0: ["2"], 1: ["4"]])
    }

    // MARK: Settings

    @Test func aRestoreReplacesTheSettings() throws {
        let device = defaults()
        device.set("Claret", forKey: Setting.accent.rawValue)
        device.set(["play", "queue"], forKey: Setting.swipeLeading.rawValue)
        device.set("http://cache", forKey: "server.info")
        let settings: [String: JSONValue] = [
            Setting.accent.rawValue: .string("Green"), Setting.scrobbles.rawValue: .bool(false),
            "server.url": .string("x"),
        ]
        BackupSettings.replace(in: device, with: settings)
        #expect(device.string(forKey: Setting.accent.rawValue) == "Green")
        #expect(device.object(forKey: Setting.scrobbles.rawValue) as? Bool == false)
        #expect(device.object(forKey: Setting.swipeLeading.rawValue) == nil)
        #expect(device.string(forKey: "server.info") == "http://cache")
        #expect(device.object(forKey: "server.url") == nil)
    }

    /// Klassik 0.32.0 and earlier wrote the strength of the player tint, a setting that no longer exists. Both forms
    /// of such a file restore, also with a value of another type, and the strength does not reach the device.
    @Test(arguments: ["2.5", "strong"], ["backup-valid-device-version-1", "backup-valid-device"])
    func aBackupWithTheStrengthOfThePlayerTintRestores(strength: String, fixture: String) throws {
        let text = try #require(String(data: BackupFixtures.data(fixture), encoding: .utf8))
        #expect(text.contains("tintStrength: 2\n"))
        let old = Data(text.replacingOccurrences(of: "tintStrength: 2\n", with: "tintStrength: \(strength)\n").utf8)
        let file = try Backup.read(old)
        let settings = try #require(file.settings)
        #expect(settings[Setting.scrobbles.rawValue] == .bool(false))
        #expect(!settings.keys.contains { $0.contains("tintStrength") })

        let device = defaults()
        BackupSettings.replace(in: device, with: settings)
        #expect(device.object(forKey: Setting.scrobbles.rawValue) as? Bool == false)
        #expect(device.object(forKey: "player.tintStrength") == nil)
        let again = try #require(String(data: file.encoded(), encoding: .utf8))
        #expect(!again.contains("tintStrength"))
    }

    @Test func settingsTravelAsPlainJSON() throws {
        let device = defaults()
        device.set(false, forKey: Setting.scrobbles.rawValue)
        device.set(["play", ""], forKey: Setting.swipeTrailing.rawValue)
        device.set(Data(#"{"conditions":[]}"#.utf8), forKey: Setting.classicalFilter.rawValue)
        device.set(1_000_000, forKey: "store.cacheLimit")

        let settings = BackupSettings.read(device)
        #expect(
            settings == [
                Setting.scrobbles.rawValue: .bool(false),
                Setting.swipeTrailing.rawValue: .array([.string("play"), .string("")]),
                Setting.classicalFilter.rawValue: .object(["conditions": .array([])]),
            ])

        let restored = defaults()
        BackupSettings.replace(in: restored, with: settings)
        #expect(BackupSettings.read(restored) == settings)
    }

    /// The list of the settings does not matter here: a new type must make the way before a setting uses it.
    @Test(arguments: Setting.BackupKind.allCases)
    func everyTypeOfABackupMakesTheWayThroughAFile(kind: Setting.BackupKind) throws {
        let value: JSONValue =
            switch kind {
            case .string: .string("text")
            case .bool: .bool(true)
            case .strings: .array([.string("one"), .string("")])
            case .json: .object(["conditions": .array([])])
            }
        let device = defaults()
        #expect(kind.accepts(value))
        kind.write(value, to: device, key: "key")
        #expect(kind.read(from: device, key: "key") == value)
        kind.write(.null, to: device, key: "key")
        #expect(kind.read(from: device, key: "key") == value)
    }

    // MARK: The library

    /// The export reads the recording description from the library: work, album, performers, durations and IDs.
    @Test func theLibraryDescribesARecording() throws {
        func song(_ id: String, _ number: Int) -> Song {
            Song(
                id: id, title: "Movement \(number)", album: "Kleiber conducts Beethoven", albumId: "album-1",
                track: number, year: 1975, duration: 400 + number, displayComposer: "Ludwig van Beethoven",
                works: [Song.Work(name: "Symphony No. 5", musicBrainzId: Self.workID)],
                movements: [Song.Movement(name: "M\(number)", number: number, count: 2)],
                musicBrainzId: number == 1 ? Self.firstTrack : "not-an-id")
        }
        let index = WorkIndex(songs: [song("s1", 1), song("s2", 2)])
        let key = "mbid:\(Self.workID)|album-1"

        let recording = index.backupRecording(key)
        #expect(
            recording.work
                == .init(composer: "Ludwig van Beethoven", title: "Symphony No. 5", musicBrainz: Self.workID))
        #expect(recording.album == "Kleiber conducts Beethoven")
        #expect(recording.movements.map(\.position) == [1, 2])
        #expect(recording.movements.map(\.duration) == [401, 402])
        #expect(recording.duration == 803)
        // A tag that holds no UUID stays out of the file, so the file keeps the schema.
        #expect(recording.movements.map(\.musicBrainz) == [Self.firstTrack, nil])
        #expect(index.backupCandidates.map(\.tracks) == [[Self.firstTrack, "not-an-id"]])
        #expect(index.backupRecording("gone") == Backup.Recording(key: "gone", movements: []))
    }
}
