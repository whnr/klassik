import Foundation

/// A Klassik data file: the full backup of one listener, or the notes of one recording. One versioned JSON format
/// serves both, and `docs/backup/README.md` describes it. The file holds no password and no token.
struct Backup: Codable, Equatable, Sendable {
    nonisolated static let format = "de.whnr.klassik.data"
    nonisolated static let version = 1
    /// The file names its own documentation, so that a person or a tool that finds the file can read the format.
    nonisolated static let documentation = "https://github.com/whnr/klassik/blob/main/docs/backup/README.md"

    enum Scope: String, Codable, Sendable {
        /// Every section: a full backup.
        case device
        /// Only the notes of one recording, to share them. It names no server and no user.
        case notes
    }

    /// The server and user of a full backup. Never a password.
    struct Listener: Codable, Equatable, Sendable {
        var server: String
        var username: String
    }

    /// What a note sits on, described so that another server, or a re-scanned library, can find it again. `key` is
    /// the recording ID of the server that wrote the file.
    struct Recording: Codable, Equatable, Hashable, Sendable {
        struct Work: Codable, Equatable, Hashable, Sendable {
            var musicBrainz: String?
            var composer: String
            var title: String
        }

        struct Movement: Codable, Equatable, Hashable, Sendable {
            var title: String
            /// The MusicBrainz recording ID of the track.
            var musicBrainz: String?
        }

        var key: String
        var work: Work?
        var album: String?
        var year: Int?
        var performers: [String] = []
        /// The movements in the order of the recording, so a note's `movement` names one of them.
        var movements: [Movement] = []
    }

    struct Note: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var recording: Recording
        var movement: Int
        var at: Double
        var end: Double?
        var text: String

        var note: ListeningNote { ListeningNote(id: id, movement: movement, at: at, end: end, text: text) }
    }

    var format = Backup.format
    var version = Backup.version
    var documentation = Backup.documentation
    var exported: Date
    /// The app version that wrote the file.
    var app: String
    var scope: Scope
    var listener: Listener?
    /// A missing section means "no change" on import.
    var notes: [Note]?
    var favouriteWorks: [String]?
    var recentSearches: [RecentSearch]?
    var library: LibrarySetup?
    var settings: [String: JSONValue]?
}

/// Why a file does not import. The file stays unread, and the device data stays as it was.
enum BackupError: Error, Equatable {
    /// The file is not JSON, or not a Klassik data file.
    case notKlassik
    /// The file comes from a format version that this build does not know.
    case unknownVersion(Int)
    /// The file names a known version but a section does not read.
    case unreadable(String)
}

// MARK: Reading and writing

extension Backup {
    private struct Header: Decodable {
        var format: String?
        var version: Int?
    }

    /// Reads a file. A file of another format or of an unknown version is refused as a whole.
    static func read(_ data: Data) throws -> Backup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let header = try? decoder.decode(Header.self, from: data), header.format == format else {
            throw BackupError.notKlassik
        }
        guard let version = header.version else { throw BackupError.notKlassik }
        guard version == Self.version else { throw BackupError.unknownVersion(version) }
        do {
            return try decoder.decode(Backup.self, from: data)
        } catch {
            throw BackupError.unreadable(String(describing: error))
        }
    }

    /// Readable by a person: sorted keys, indented, dates as ISO 8601.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}

// MARK: Export

extension Backup {
    /// A full backup of the listener's device file and settings. Notes that wait unplaced go out with their own
    /// description, so that the next device can place them.
    static func device(
        _ data: DeviceStore.Data, settings: [String: JSONValue], listener: ServerCredentials?,
        describe: (String) -> Recording, exported: Date, app: String
    ) -> Backup {
        let placed = data.notes.keys.sorted().flatMap { key in
            let recording = describe(key)
            return (data.notes[key] ?? []).map { Note($0, on: recording) }
        }
        return Backup(
            exported: exported, app: app, scope: .device,
            listener: listener.map { Listener($0) }, notes: placed + data.unplacedNotes,
            favouriteWorks: data.favouriteWorks.sorted(), recentSearches: data.recentSearches,
            library: data.library, settings: settings)
    }

    /// The notes of one recording, to share. The file names no server and no user.
    static func notes(
        of recording: Recording, in data: DeviceStore.Data, exported: Date, app: String
    ) -> Backup {
        Backup(
            exported: exported, app: app, scope: .notes,
            notes: (data.notes[recording.key] ?? []).map { Note($0, on: recording) })
    }
}

extension Backup.Note {
    init(_ note: ListeningNote, on recording: Backup.Recording) {
        self.init(
            id: note.id, recording: recording, movement: note.movement, at: note.at, end: note.end, text: note.text)
    }
}

extension Backup.Listener {
    /// The server address without a user or password, even when the stored address carries them.
    init(_ credentials: ServerCredentials) {
        var parts = URLComponents(url: credentials.url, resolvingAgainstBaseURL: false)
        parts?.user = nil
        parts?.password = nil
        self.init(server: parts?.url?.absoluteString ?? "", username: credentials.username)
    }
}

// MARK: Import

extension Backup {
    /// A recording of this server, as the import matches notes against it.
    struct Candidate: Equatable, Sendable {
        var id: String
        var workMusicBrainz: String?
        var album: String
        var year: Int?
        /// The MusicBrainz recording ID of each movement, in the order of the recording.
        var tracks: [String?]
    }

    /// What an import did.
    struct Report: Equatable, Sendable {
        var added = 0
        /// Notes that the device already holds: the same ID, or the same place, time and text.
        var skipped = 0
        /// Notes with no recording on this server. They wait in the unplaced list.
        var unplaced = 0
    }

    /// Adds the notes of the file. A note never replaces or deletes one on the device. A note with no match on this
    /// server waits in the unplaced list with its description, because the listener may sign in to another server.
    /// The recordings must come from a loaded library; an empty list places nothing.
    @discardableResult
    func importNotes(into data: inout DeviceStore.Data, recordings: [Candidate]) -> Report {
        Self.add(notes ?? [], into: &data, recordings: recordings)
    }

    /// A full restore: adds notes, favourite works and recent searches, and replaces the Library rows and the
    /// settings when the file holds them. Pending star changes and the scrobble queue are never in a file.
    @discardableResult
    func restore(into data: inout DeviceStore.Data, defaults: UserDefaults, recordings: [Candidate]) -> Report {
        let report = importNotes(into: &data, recordings: recordings)
        if let favouriteWorks { data.favouriteWorks.formUnion(favouriteWorks) }
        if let recentSearches {
            let known = Set(data.recentSearches.map(\.id))
            let keys = Set(data.recentSearches.map(\.key))
            let added = recentSearches.filter { !known.contains($0.id) && !keys.contains($0.key) }
            data.recentSearches = Array((data.recentSearches + added).prefix(RecentSearches.limit))
        }
        if let library { data.library = library }
        if let settings { BackupSettings.replace(in: defaults, with: settings) }
        return report
    }

    /// Tries the unplaced notes again, after a sync or a sign-in to another server. Placed notes leave the list.
    @discardableResult
    static func placeUnplaced(in data: inout DeviceStore.Data, recordings: [Candidate]) -> Report {
        let waiting = data.unplacedNotes
        data.unplacedNotes = []
        return add(waiting, into: &data, recordings: recordings)
    }

    private static func add(_ notes: [Note], into data: inout DeviceStore.Data, recordings: [Candidate]) -> Report {
        var report = Report()
        for note in notes {
            let known = data.notes.values.contains { $0.contains { $0.id == note.id } }
            if known || data.unplacedNotes.contains(where: { $0.id == note.id }) {
                report.skipped += 1
                continue
            }
            guard let place = place(note, in: recordings) else {
                data.unplacedNotes.append(note)
                report.unplaced += 1
                continue
            }
            var placed = note.note
            placed.movement = place.movement
            let existing = data.notes[place.recording] ?? []
            if existing.contains(where: { sameContent($0, placed) }) {
                report.skipped += 1
                continue
            }
            data.notes[place.recording, default: []].append(placed)
            report.added += 1
        }
        return report
    }

    /// A note typed again has another ID and is the same note.
    private static func sameContent(_ one: ListeningNote, _ other: ListeningNote) -> Bool {
        (one.movement, one.at, one.end, one.text) == (other.movement, other.at, other.end, other.text)
    }

    /// The same recording ID first, then the MusicBrainz ID of the note's movement, then the MusicBrainz work ID
    /// with the album and year. A MusicBrainz track match moves the note to that track's movement.
    static func place(_ note: Note, in recordings: [Candidate]) -> NotePlace? {
        let recording = note.recording
        let movement = note.movement
        if let same = recordings.first(where: { $0.id == recording.key }), same.tracks.indices.contains(movement) {
            return NotePlace(recording: same.id, movement: movement)
        }
        let track = recording.movements.indices.contains(movement) ? recording.movements[movement].musicBrainz : nil
        if let track, !track.isEmpty {
            for candidate in recordings {
                if let found = candidate.tracks.firstIndex(of: track) {
                    return NotePlace(recording: candidate.id, movement: found)
                }
            }
        }
        guard let work = recording.work?.musicBrainz, !work.isEmpty else { return nil }
        let same = recordings.first {
            $0.workMusicBrainz == work && $0.album == recording.album && $0.year == recording.year
        }
        guard let same, same.tracks.indices.contains(movement) else { return nil }
        return NotePlace(recording: same.id, movement: movement)
    }
}

// MARK: Settings

/// The settings that a full backup carries, by their `UserDefaults` key. A key outside this list never enters a
/// file and never leaves one: no server answer, no cache, no device limit, no playback position.
enum BackupSettings {
    enum Kind: Sendable {
        case string, bool, double, strings
        /// A value that the app stores as JSON bytes. The file holds it as JSON, so that a person can read it.
        case json
    }

    nonisolated static let keys: [String: Kind] = [
        AccentFamily.storageKey: .string,
        TimelineSide.storageKey: .string,
        ComposerWorks.separatesPartialKey: .bool,
        SwipeSettings.leadingKey: .strings,
        SwipeSettings.trailingKey: .strings,
        CoverWash.strengthKey: .double,
        PlaybackSession.scrobblesKey: .bool,
        PlaybackSession.levelingKey: .string,
        PlaybackSession.showsAudioQualityKey: .bool,
        PlaybackSession.closesMP3GapsKey: .bool,
        Localization.fallbackKey: .string,
        Library.filterKey: .json,
    ]

    /// The settings that the listener changed. A setting at its default is not stored and stays out.
    static func read(_ defaults: UserDefaults) -> [String: JSONValue] {
        var settings: [String: JSONValue] = [:]
        for (key, kind) in keys where defaults.object(forKey: key) != nil {
            switch kind {
            case .string: settings[key] = defaults.string(forKey: key).map(JSONValue.string)
            case .bool: settings[key] = .bool(defaults.bool(forKey: key))
            case .double: settings[key] = .double(defaults.double(forKey: key))
            case .strings: settings[key] = defaults.stringArray(forKey: key).map { .array($0.map(JSONValue.string)) }
            case .json:
                let bytes = defaults.data(forKey: key)
                settings[key] = bytes.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
            }
        }
        return settings
    }

    /// Replaces every backed-up setting: a key that the file leaves out goes back to its default. A value of the
    /// wrong type also leaves its default.
    static func replace(in defaults: UserDefaults, with settings: [String: JSONValue]) {
        for (key, kind) in keys {
            defaults.removeObject(forKey: key)
            guard let value = settings[key] else { continue }
            switch (kind, value) {
            case (.string, .string(let text)): defaults.set(text, forKey: key)
            case (.bool, .bool(let flag)): defaults.set(flag, forKey: key)
            case (.double, .double(let number)): defaults.set(number, forKey: key)
            case (.double, .int(let number)): defaults.set(Double(number), forKey: key)
            case (.strings, .array(let items)):
                let texts = items.compactMap { item -> String? in
                    if case .string(let text) = item { return text }
                    return nil
                }
                defaults.set(texts, forKey: key)
            case (.json, _): defaults.set(try? JSONEncoder().encode(value), forKey: key)
            default: continue
            }
        }
    }
}
