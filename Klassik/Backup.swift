import Foundation
import UniformTypeIdentifiers
internal import Yams

/// A Klassik data file: the full backup of one listener, or the notes of one recording or one work. The CUE schema
/// `docs/backup/klassik-data.cue` defines the format. The app cannot run CUE, so `validate` repeats its rules, and
/// `BackupTests` checks both against the same example files. The file holds no password and no token.
struct Backup: Codable, Equatable, Sendable {
    nonisolated static let format = "de.whnr.klassik.data"
    /// Version 1 wrote a condition as a bare list of terms and a setting under its stored key with dots. The reader
    /// still takes both forms; `BackupShape` turns them into the one form of the types. Before version 3 a notes
    /// file held exactly one recording.
    nonisolated static let version = 3
    /// The file names its schema, so that a person, a language model or a tool that finds the file can read it.
    nonisolated static let schemaAddress = "https://github.com/whnr/klassik/blob/main/docs/backup/klassik-data.cue"

    enum Scope: String, Codable, Sendable {
        /// Every section: a full backup.
        case device
        /// One recording, or the recordings of one work, with every movement and its notes, to share or to fill in.
        /// No server and no user.
        case notes
    }

    /// The server and user of a full backup. Never a password.
    struct Listener: Codable, Equatable, Sendable {
        var server: String
        var username: String
    }

    /// A recording, described so that another server, or a library scanned again, finds it.
    struct Recording: Codable, Equatable, Sendable {
        struct Work: Codable, Equatable, Sendable {
            var composer: String
            var title: String
            var musicBrainz: String?
        }

        /// The recording ID on the server that wrote the file.
        var key: String
        var work: Work?
        var album: String?
        var year: Int?
        var performers: [String]?
        /// The sum of the movements, in seconds.
        var duration: Double?
        /// Every movement, in the order of the recording.
        var movements: [Movement]
    }

    struct Movement: Codable, Equatable, Sendable {
        /// 1 for the first movement.
        var position: Int
        var title: String
        var duration: Double?
        /// The MusicBrainz recording ID of the track.
        var musicBrainz: String?
        var notes: [Note]?
    }

    struct Note: Codable, Equatable, Sendable {
        /// A note that a person adds to a file may have none; the import gives it one.
        var id: UUID?
        var at: Double
        var end: Double?
        var text: String
    }

    var format = Backup.format
    var version = Backup.version
    var schema = Backup.schemaAddress
    var exported: Date
    /// The app version that wrote the file.
    var app: String
    var scope: Scope
    var listener: Listener?
    /// A missing section means "no change" on import.
    var recordings: [Recording]?
    var favouriteWorks: [String]?
    var recentSearches: [RecentSearch]?
    var library: LibrarySetup?
    /// By stored key, such as `player.tintStrength`. The file nests one map for each dot.
    var settings: [String: JSONValue]?
    var decisions: Decisions?
}

/// The encoding of the data files, in one place. A file is YAML, so that a person can read it and fill in notes.
/// The Codable layer stays JSON: YAML is only the text around it, so dates and numbers keep one set of rules.
enum BackupCoding {
    /// The type of the file in the system file dialogs. It also gives the file name extension.
    static var contentType: UTType { .yaml }

    /// Keys in reading order: what the file is, what it describes, then its lists. Other keys follow alphabetically.
    private static let keyOrder = [
        "format", "version", "schema", "scope", "exported", "app", "listener", "server", "username", "key",
        "position", "work", "composer", "title", "album", "year", "composers", "performers", "duration", "musicBrainz",
        "at", "end", "text", "id", "recordings", "movements", "notes",
    ]

    /// The YAML 1.2 core schema, as `cue vet` reads YAML. `yes` and a date stay text, so the app and the schema agree.
    private static let resolver: Resolver = {
        let number = #"[-+]?(?:\.[0-9]+|[0-9]+(?:\.[0-9]*)?)(?:[eE][-+]?[0-9]+)?"#
        let special = #"[-+]?\.(?:inf|Inf|INF)|\.(?:nan|NaN|NAN)"#
        do {
            return try Resolver.basic
                .appending(.null, "^(?:~|null|Null|NULL|)$")
                .appending(.bool, "^(?:true|True|TRUE|false|False|FALSE)$")
                .appending(.int, "^(?:[-+]?[0-9]+|0o[0-7]+|0x[0-9a-fA-F]+)$")
                .appending(.float, "^(?:\(number)|\(special))$")
        } catch {
            fatalError("A resolver pattern does not compile: \(error)")
        }
    }()

    /// Readable by a person: keys in reading order, dates in RFC 3339, no line wrap, text with line breaks as a block.
    static func encode(_ file: Backup) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let object = try BackupShape.written(JSONSerialization.jsonObject(with: encoder.encode(file)))
        return try Data(Yams.serialize(node: node(object), indent: 2, width: -1, allowUnicode: true).utf8)
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = date(text) else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: decoder.codingPath, debugDescription: "Not an RFC 3339 time"))
            }
            return date
        }
        return try decoder.decode(type, from: json(data))
    }

    /// An RFC 3339 time, as CUE's `time.Time` reads it: with or without fractions of a second, in any time zone.
    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    /// The YAML text as JSON, in the form of the Codable types. A JSON file is also YAML, so it reads too.
    static func json(_ data: Data) throws -> Data {
        guard let text = String(data: data, encoding: .utf8), let root = try Yams.compose(yaml: text, resolver) else {
            throw BackupError.notKlassik
        }
        return try JSONSerialization.data(withJSONObject: BackupShape.read(value(root)), options: [.fragmentsAllowed])
    }

    private static func value(_ node: Node) throws -> Any {
        switch node {
        case .scalar(let scalar):
            guard scalar.style == .plain || scalar.style == .any else { return scalar.string }
            switch resolver.resolveTag(of: node) {
            case .null: return NSNull()
            case .bool: return scalar.string.lowercased() == "true"
            case .int:
                if let int = Int64.construct(from: scalar) { return int }
                return try finite(Double.construct(from: scalar))
            case .float: return try finite(Double.construct(from: scalar))
            default: return scalar.string
            }
        case .mapping(let mapping):
            var object: [String: Any] = [:]
            for (key, value) in mapping {
                guard let key = key.scalar?.string else { throw BackupError.notKlassik }
                object[key] = try self.value(value)
            }
            return object
        case .sequence(let sequence):
            return try sequence.map(value)
        case .alias:
            throw BackupError.notKlassik
        }
    }

    /// JSON has no infinity and no NaN.
    private static func finite(_ number: Double?) throws -> Double {
        guard let number, number.isFinite else { throw BackupError.notKlassik }
        return number
    }

    private static func node(_ value: Any) -> Node {
        switch value {
        case let object as [String: Any]:
            let keys = object.keys.sorted { lhs, rhs in
                let left = keyOrder.firstIndex(of: lhs) ?? keyOrder.count
                let right = keyOrder.firstIndex(of: rhs) ?? keyOrder.count
                return left == right ? lhs < rhs : left < right
            }
            return Node(keys.map { (Node.scalar($0.represented()), node(object[$0]!)) })
        case let array as [Any]:
            return Node(array.map(node))
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .scalar(number.boolValue.represented()) }
            if CFNumberIsFloatType(number as CFNumber) {
                return Node(String(describing: number.doubleValue), Tag(.float))
            }
            return Node(String(number.int64Value), Tag(.int))
        case let text as String where text.contains("\n"):
            return Node(text, Tag(.str), .literal)
        case let text as String:
            return .scalar(text.represented())
        default:
            return .scalar(NSNull().represented())
        }
    }
}

/// The form of a file around the Codable types, which the device file shares. A person reads nested maps: a
/// condition is a map whose `anyOf` lists its terms, and each dot of a stored setting key is one level of maps.
/// The reader also takes the form of version 1: a condition as a bare list, a setting under its key with dots.
enum BackupShape {
    /// The terms of one condition, which join with "or".
    static let anyOf = "anyOf"

    static func written(_ file: Any) -> Any {
        guard var file = file as? [String: Any] else { return file }
        if let searches = file["recentSearches"] as? [Any] { file["recentSearches"] = searches.map(wrapped) }
        if var library = file["library"] as? [String: Any], knows(library), let rows = library["rows"] as? [Any] {
            library["rows"] = rows.map(wrapped)
            file["library"] = library
        }
        if let settings = file["settings"] as? [String: Any] { file["settings"] = nested(settings) }
        return file
    }

    static func read(_ file: Any) -> Any {
        guard var file = file as? [String: Any] else { return file }
        if let searches = file["recentSearches"] as? [Any] { file["recentSearches"] = searches.map(unwrapped) }
        if var library = file["library"] as? [String: Any], knows(library), let rows = library["rows"] as? [Any] {
            library["rows"] = rows.map(unwrapped)
            file["library"] = library
        }
        if let settings = file["settings"] as? [String: Any] { file["settings"] = flat(settings) }
        return file
    }

    /// A Library setup of a newer version is kept as read, so its form stays as it is.
    private static func knows(_ library: [String: Any]) -> Bool {
        // The reader gives Int64 and JSONSerialization gives NSNumber; both cast to Int64.
        (library["version"] as? Int64).map { $0 <= Int64(LibrarySetup.version) } ?? false
    }

    /// A recent search or a Library row, with each condition as a map.
    private static func wrapped(_ item: Any) -> Any {
        guard var item = item as? [String: Any], let conditions = item["conditions"] as? [Any] else { return item }
        item["conditions"] = conditions.map { condition -> Any in
            guard let terms = condition as? [Any] else { return condition }
            return [anyOf: terms]
        }
        return item
    }

    private static func unwrapped(_ item: Any) -> Any {
        guard var item = item as? [String: Any], let conditions = item["conditions"] as? [Any] else { return item }
        item["conditions"] = conditions.map { condition -> Any in
            guard let map = condition as? [String: Any], let terms = map[anyOf] else { return condition }
            return terms
        }
        return item
    }

    /// The levels of maps that hold a stored setting in the file. Each level names its part once. Split at its dots,
    /// the key of the text fallback would sit under a second `settings:`, and the classical filter under a second
    /// `library:` and `rules: rules:`.
    static func path(_ key: String) -> [String] {
        switch key {
        case Localization.fallbackKey: ["textFallback"]
        case Library.filterKey: ["classicalFilter"]
        default: key.split(separator: ".").map(String.init)
        }
    }

    /// The settings in maps. A key whose level already holds a value stays as it is.
    private static func nested(_ settings: [String: Any]) -> [String: Any] {
        var tree: [String: Any] = [:]
        for (key, value) in settings.sorted(by: { $0.key < $1.key }) {
            if !insert(value, at: path(key)[...], into: &tree) { tree[key] = value }
        }
        return tree
    }

    private static func insert(_ value: Any, at path: ArraySlice<String>, into tree: inout [String: Any]) -> Bool {
        guard let first = path.first else { return false }
        if path.count == 1 {
            guard tree[first] == nil else { return false }
            tree[first] = value
            return true
        }
        var branch: [String: Any]
        switch tree[first] {
        case nil: branch = [:]
        case let existing as [String: Any]: branch = existing
        default: return false
        }
        guard insert(value, at: path.dropFirst(), into: &branch) else { return false }
        tree[first] = branch
        return true
    }

    /// Each setting that Klassik backs up, by its stored key. It reads from its path, from its stored key split
    /// into maps, or from its key with dots. Other keys are settings of a newer build and stay out.
    private static func flat(_ settings: [String: Any]) -> [String: Any] {
        var flat: [String: Any] = [:]
        for key in BackupSettings.keys.keys {
            let split = key.split(separator: ".").map(String.init)
            if let value = value(at: path(key), in: settings) ?? value(at: split, in: settings) ?? settings[key] {
                flat[key] = value
            }
        }
        return flat
    }

    private static func value(at path: [String], in tree: [String: Any]) -> Any? {
        var level: Any? = tree
        for part in path { level = (level as? [String: Any])?[part] }
        return level
    }
}

/// Why a file does not import. The file stays unread, and the device data stays as it was.
enum BackupError: Error, Equatable {
    /// The file is not YAML, or not a Klassik data file.
    case notKlassik
    /// The file comes from a format version that this build does not know.
    case unknownVersion(Int)
    /// The file breaks a rule of the schema at a field, named as CUE names it: `recordings.0.movements.1.notes.0.end`.
    case invalid(String, BackupRule)
    /// A full backup on the recording page, or a notes file in Settings.
    case wrongScope(Backup.Scope)
    /// The notes file describes another recording than the page.
    case otherRecording(String)
    /// The notes file describes another work than the page.
    case otherWork(String)
    /// A notes file with several recordings on the page of one of them. An import there would leave out the notes of
    /// the others.
    case severalRecordings
}

/// A rule of `docs/backup/klassik-data.cue`.
enum BackupRule: Equatable, Sendable {
    case missing
    /// The wrong type of value, or a text that is no ID, time or known word.
    case form
    case blank
    case notUUID
    case negative
    case endNotAfterStart
    case afterMovementEnd
    case position(Int)
    case noMovements
    /// The rule of versions 1 and 2.
    case oneRecording
    case noRecordings
    case oneWork
    case notInNotesFile
    case year
}

extension BackupError: LocalizedError {
    var errorDescription: String? { message }

    private var message: String {
        switch self {
        case .notKlassik: L("This is not a Klassik notes or backup file.")
        case .unknownVersion(let version):
            L("This file has format version \(version). This Klassik reads version \(Backup.version).")
        case .invalid(let field, let rule): L("The file breaks a rule at \(field): \(rule.text)")
        case .wrongScope(.device): L("This is a full backup. Restore it in Settings.")
        case .wrongScope(.notes):
            L("This file holds listening notes. Import it from the menu of the work or the recording.")
        case .otherRecording(let name): L("This file holds the notes of another recording: \(name).")
        case .otherWork(let name): L("This file holds the notes of another work: \(name).")
        case .severalRecordings:
            L("This file holds the notes of several recordings. Import it from the menu of the work.")
        }
    }

    /// The field of a decoding error, named as CUE names it.
    init(_ error: DecodingError) {
        func path(_ keys: [any CodingKey]) -> String {
            keys.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        }
        switch error {
        case .keyNotFound(let key, let context): self = .invalid(path(context.codingPath + [key]), .missing)
        case .valueNotFound(_, let context), .typeMismatch(_, let context), .dataCorrupted(let context):
            self = .invalid(path(context.codingPath), .form)
        @unknown default: self = .notKlassik
        }
    }
}

extension BackupRule {
    var text: String {
        switch self {
        case .missing: L("a required field is missing.")
        case .form: L("the value has the wrong type or form.")
        case .blank: L("the text is empty.")
        case .notUUID: L("the ID is not a UUID.")
        case .negative: L("the time is below 0.")
        case .endNotAfterStart: L("the end is not after the start.")
        case .afterMovementEnd: L("the time is after the end of the movement.")
        case .position(let expected): L("the position must be \(expected).")
        case .noMovements: L("the recording lists no movements.")
        case .oneRecording: L("a notes file of version 1 or 2 holds exactly one recording.")
        case .noRecordings: L("the notes file lists no recordings.")
        case .oneWork: L("a notes file holds the recordings of one work only.")
        case .notInNotesFile: L("a notes file holds only recordings and their notes.")
        case .year: L("the year is not between 1 and 9999.")
        }
    }
}

// MARK: Reading and writing

extension Backup {
    private struct Header: Decodable {
        var format: String?
        var version: Int?
    }

    /// The Library rows as read, because `LibrarySetup` keeps a form that it cannot read instead of refusing it.
    private struct Sections: Decodable {
        var library: JSONValue?
    }

    /// Reads a file and checks it against the rules of the schema. A file that breaks one is refused as a whole.
    static func read(_ data: Data) throws -> Backup {
        guard let header = try? BackupCoding.decode(Header.self, from: data), header.format == format,
            let version = header.version
        else { throw BackupError.notKlassik }
        guard (1...Self.version).contains(version) else { throw BackupError.unknownVersion(version) }
        let file: Backup
        let sections: Sections
        do {
            file = try BackupCoding.decode(Backup.self, from: data)
            sections = try BackupCoding.decode(Sections.self, from: data)
        } catch let error as DecodingError {
            throw BackupError(error)
        }
        try file.validate(library: sections.library)
        return file
    }

    func encoded() throws -> Data {
        try BackupCoding.encode(self)
    }
}

// MARK: The rules of the schema

extension Backup {
    /// The rules of `docs/backup/klassik-data.cue` that the decoder does not check by type.
    func validate(library raw: JSONValue? = nil) throws {
        switch scope {
        case .device:
            guard listener != nil else { throw BackupError.invalid("listener", .missing) }
        case .notes:
            let others: [(String, Bool)] = [
                ("listener", listener != nil), ("favouriteWorks", favouriteWorks != nil),
                ("recentSearches", recentSearches != nil), ("library", library != nil), ("settings", settings != nil),
                ("decisions", decisions != nil),
            ]
            if let field = others.first(where: { $0.1 })?.0 { throw BackupError.invalid(field, .notInNotesFile) }
            guard let recordings, let first = recordings.first else {
                throw BackupError.invalid("recordings", .noRecordings)
            }
            guard version >= 3 || recordings.count == 1 else { throw BackupError.invalid("recordings", .oneRecording) }
            // The MusicBrainz ID may differ, because it comes from the tags of each recording.
            for (index, recording) in recordings.enumerated() {
                let namesFirst =
                    recording.work?.composer == first.work?.composer && recording.work?.title == first.work?.title
                guard namesFirst else { throw BackupError.invalid("recordings.\(index).work", .oneWork) }
            }
        }
        if let listener {
            try Self.text(listener.server, at: "listener.server")
            try Self.text(listener.username, at: "listener.username")
        }
        for (index, work) in (favouriteWorks ?? []).enumerated() { try Self.text(work, at: "favouriteWorks.\(index)") }
        if let raw { try Self.validateLibrary(raw) }
        if let settings { try BackupSettings.validate(settings) }
        try decisions?.validate(at: "decisions")
        for (index, recording) in (recordings ?? []).enumerated() { try recording.validate(at: "recordings.\(index)") }
    }

    private static func validateLibrary(_ raw: JSONValue) throws {
        guard case .object(let object) = raw else { throw BackupError.invalid("library", .form) }
        guard let version = object["version"] else { throw BackupError.invalid("library.version", .missing) }
        guard case .int(let number) = version, number >= 1 else { throw BackupError.invalid("library.version", .form) }
        guard let rows = object["rows"] else { throw BackupError.invalid("library.rows", .missing) }
        guard case .array = rows else { throw BackupError.invalid("library.rows", .form) }
    }

    /// CUE's `=~"\S"`: at least one character that is not a space, tab, line feed, form feed or carriage return.
    static func isText(_ text: String) -> Bool {
        let blank: Set<Unicode.Scalar> = [" ", "\t", "\n", "\u{0C}", "\r"]
        return text.unicodeScalars.contains { !blank.contains($0) }
    }

    static func text(_ text: String, at field: String) throws {
        guard isText(text) else { throw BackupError.invalid(field, .blank) }
    }

    static func uuid(_ text: String, at field: String) throws {
        guard isUUID(text) else { throw BackupError.invalid(field, .notUUID) }
    }

    static func seconds(_ value: Double, at field: String) throws {
        guard value >= 0 else { throw BackupError.invalid(field, .negative) }
    }

    nonisolated static func isUUID(_ text: String) -> Bool { UUID(uuidString: text) != nil }
}

extension Backup.Recording {
    func validate(at field: String) throws {
        try Backup.text(key, at: "\(field).key")
        if let work {
            try Backup.text(work.composer, at: "\(field).work.composer")
            try Backup.text(work.title, at: "\(field).work.title")
            if let id = work.musicBrainz { try Backup.uuid(id, at: "\(field).work.musicBrainz") }
        }
        if let year, !(1...9999).contains(year) { throw BackupError.invalid("\(field).year", .year) }
        for (index, name) in (performers ?? []).enumerated() {
            try Backup.text(name, at: "\(field).performers.\(index)")
        }
        if let duration { try Backup.seconds(duration, at: "\(field).duration") }
        guard !movements.isEmpty else { throw BackupError.invalid("\(field).movements", .noMovements) }
        for (index, movement) in movements.enumerated() {
            try movement.validate(at: "\(field).movements.\(index)", position: index + 1)
        }
    }
}

extension Backup.Movement {
    func validate(at field: String, position expected: Int) throws {
        guard position == expected else { throw BackupError.invalid("\(field).position", .position(expected)) }
        if let duration { try Backup.seconds(duration, at: "\(field).duration") }
        if let musicBrainz { try Backup.uuid(musicBrainz, at: "\(field).musicBrainz") }
        for (index, note) in (notes ?? []).enumerated() {
            let place = "\(field).notes.\(index)"
            try Backup.seconds(note.at, at: "\(place).at")
            if let end = note.end, end <= note.at { throw BackupError.invalid("\(place).end", .endNotAfterStart) }
            try Backup.text(note.text, at: "\(place).text")
            if let duration, note.at > duration { throw BackupError.invalid("\(place).at", .afterMovementEnd) }
            if let duration, let end = note.end, end > duration {
                throw BackupError.invalid("\(place).end", .afterMovementEnd)
            }
        }
    }
}

// MARK: Export

extension Backup {
    /// The notes file of one recording, or of every recording of one work: every movement, with the notes on it. A
    /// recording without notes gives a template that a person or a language model fills in at the right movement.
    /// `notes` holds the notes of the device by recording ID.
    static func notes(
        of recordings: [Recording], notes: [String: [ListeningNote]], exported: Date, app: String
    ) -> Backup {
        Backup(
            exported: exported, app: app, scope: .notes,
            recordings: recordings.map { $0.filled(with: notes[$0.key] ?? []) })
    }

    /// A full backup of the listener's device file, settings and decisions. Notes that wait unplaced go out
    /// with their own description, so that the next device can place them.
    static func device(
        _ data: DeviceStore.Data, settings: [String: JSONValue], decisions: Decisions? = nil,
        listener: ServerCredentials?, describe: (String) -> Recording, exported: Date, app: String
    ) -> Backup {
        let placed = data.notes.keys.sorted().compactMap { key -> Recording? in
            guard let notes = data.notes[key], !notes.isEmpty else { return nil }
            return describe(key).filled(with: notes)
        }
        return Backup(
            exported: exported, app: app, scope: .device, listener: listener.map { Listener($0) },
            recordings: placed + data.unplaced, favouriteWorks: data.favouriteWorks.sorted(),
            recentSearches: data.recentSearches, library: data.library, settings: settings,
            decisions: decisions)
    }

    /// A MusicBrainz ID from the tags, or nil when the tag holds no UUID: a file never breaks the schema.
    nonisolated static func musicBrainz(_ id: String?) -> String? {
        guard let id, isUUID(id) else { return nil }
        return id
    }
}

extension Backup.Recording {
    /// Puts each note on its movement, earliest first. A note on a movement that the description lacks adds
    /// movements up to it, and a movement whose duration a note passes leaves out its duration, so no note is lost
    /// and the file keeps the rules.
    func filled(with notes: [ListeningNote]) -> Backup.Recording {
        var filled = self
        let needed = (notes.map(\.movement).max() ?? -1) + 1
        while filled.movements.count < needed {
            filled.movements.append(Backup.Movement(position: filled.movements.count + 1, title: ""))
        }
        for index in filled.movements.indices {
            let own = notes.filter { $0.movement == index }
                .sorted { ($0.at, $0.end ?? $0.at) < ($1.at, $1.end ?? $1.at) }
            filled.movements[index].notes = own.map(Backup.Note.init)
            if let duration = filled.movements[index].duration, own.contains(where: { ($0.end ?? $0.at) > duration }) {
                filled.movements[index].duration = nil
                filled.duration = nil
            }
        }
        return filled
    }

    /// "Ludwig van Beethoven, Symphony No. 5, Kleiber conducts Beethoven": names as tagged. The parts form one name
    /// and no list of things, so no "and" joins them.
    var name: String { name(of: [work?.composer, work?.title, album]) }

    /// "Ludwig van Beethoven, Symphony No. 5".
    var workName: String { name(of: [work?.composer, work?.title]) }

    private func name(of parts: [String?]) -> String {
        let parts = parts.compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? key : parts.joined(separator: ", ")
    }

    /// The number of notes on all movements.
    var noteCount: Int { movements.reduce(0) { $0 + ($1.notes?.count ?? 0) } }
}

extension Backup.Note {
    init(_ note: ListeningNote) {
        self.init(id: note.id, at: note.at, end: note.end, text: note.text)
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
        var composer: String
        var title: String
        var workMusicBrainz: String?
        var album: String
        var year: Int?
        /// The MusicBrainz recording ID of each movement, in the order of the recording.
        var tracks: [String?]
    }

    /// What an import did.
    struct Report: Equatable, Sendable {
        var added = 0
        /// Notes of the device whose ID the file holds with other text, times or movement. The file's version wins.
        var updated = 0
        /// Notes that the device already holds: the same ID and content, or the same movement, times and text.
        var skipped = 0
        /// Notes with no recording or no track on this server. They wait in the unplaced list.
        var unplaced = 0
        /// Notes on a movement that the recording does not have. A restore counts only those without a track ID.
        var dropped = 0
    }

    /// Imports a notes file onto one recording of this server. The file must describe this recording. A note with
    /// the ID of a note on the device updates that note; no note on the device is deleted.
    func importNotes(into data: inout DeviceStore.Data, recording candidate: Candidate) throws -> Report {
        guard scope == .notes, let recordings, let recording = recordings.first else {
            throw BackupError.wrongScope(scope)
        }
        guard recordings.count == 1 else { throw BackupError.severalRecordings }
        guard Self.matches(recording, candidate) else { throw BackupError.otherRecording(recording.name) }
        var report = Report()
        for movement in recording.movements {
            let notes = movement.notes ?? []
            if let index = Self.movementIndex(movement, in: candidate) {
                Self.add(notes, to: candidate, movement: index, into: &data, report: &report)
            } else {
                report.dropped += notes.count
            }
        }
        return report
    }

    /// Imports a notes file on the page of a work. A note fits one recording only, so each recording of the file finds
    /// its own. As in a restore, notes whose recording or track is not on this server wait.
    /// - Parameters:
    ///   - work: The recordings of the page. The file must describe one of them, or name their work.
    ///   - server: Every recording of this server. Other tags can split the work of the file into two works here.
    func importNotes(into data: inout DeviceStore.Data, work: [Candidate], server: [Candidate]) throws -> Report {
        guard scope == .notes, let recordings, let first = recordings.first else {
            throw BackupError.wrongScope(scope)
        }
        let isOfWork = recordings.contains { recording in
            work.contains { Self.matches(recording, $0) || Self.isSameWork(recording, $0) }
        }
        guard isOfWork else { throw BackupError.otherWork(first.workName) }
        return Self.place(recordings, into: &data, candidates: work + server)
    }

    /// A full restore: adds notes, favourite works and recent searches, and replaces the Library rows when the file
    /// holds them. The caller replaces the settings and restores the decisions after it saved the data. Pending star
    /// changes and the scrobble queue are never in a file. The recordings must come from a loaded library; an empty
    /// list places nothing.
    @discardableResult
    func restore(into data: inout DeviceStore.Data, recordings: [Candidate]) throws -> Report {
        guard scope == .device else { throw BackupError.wrongScope(scope) }
        let report = Self.place(self.recordings ?? [], into: &data, candidates: recordings)
        if let favouriteWorks { data.favouriteWorks.formUnion(favouriteWorks) }
        if let recentSearches {
            let known = Set(data.recentSearches.map(\.id))
            let keys = Set(data.recentSearches.map(\.key))
            let added = recentSearches.filter { !known.contains($0.id) && !keys.contains($0.key) }
            data.recentSearches = Array((data.recentSearches + added).prefix(RecentSearches.limit))
        }
        if let library { data.library = library }
        return report
    }

    /// Tries the unplaced notes again, after a sync or a sign-in to another server. Placed notes leave the list.
    @discardableResult
    static func placeUnplaced(in data: inout DeviceStore.Data, recordings: [Candidate]) -> Report {
        let waiting = data.unplaced
        data.unplaced = []
        return place(waiting, into: &data, candidates: recordings)
    }

    /// Each note goes to the recording that holds its track. A recording with no match, and a movement whose track
    /// this server lacks, wait in the unplaced list with their description, because a sync or another server can
    /// bring them.
    private static func place(
        _ recordings: [Recording], into data: inout DeviceStore.Data, candidates: [Candidate]
    ) -> Report {
        var report = Report()
        for recording in recordings where recording.noteCount > 0 {
            var waiting = recording
            if let matched = match(recording, in: candidates) {
                for (position, movement) in recording.movements.enumerated() {
                    guard let notes = movement.notes, !notes.isEmpty else { continue }
                    if let place = place(of: movement, matched: matched, in: candidates) {
                        add(notes, to: place.candidate, movement: place.index, into: &data, report: &report)
                    } else if movement.musicBrainz == nil {
                        report.dropped += notes.count
                    } else {
                        continue
                    }
                    waiting.movements[position].notes = []
                }
            }
            wait(waiting, in: &data, report: &report)
        }
        return report
    }

    /// The track ID decides before the position, because the tracks of one recording of a file can sit on several
    /// recordings here. The same track can also be on a compilation, so the album of the matched recording goes first.
    private static func place(
        of movement: Movement, matched: Candidate, in candidates: [Candidate]
    ) -> (candidate: Candidate, index: Int)? {
        let sameAlbum = candidates.filter { $0.album == matched.album }
        for candidate in [matched] + sameAlbum + candidates {
            if let index = trackIndex(movement, in: candidate) { return (candidate, index) }
        }
        return movementIndex(movement, in: matched).map { (matched, $0) }
    }

    /// Keeps the notes of a recording in the unplaced list, except those that the device already holds. A note that
    /// waits already takes the content of the file, as a note on the device does, and never waits twice.
    private static func wait(_ recording: Recording, in data: inout DeviceStore.Data, report: inout Report) {
        var waiting = recording
        for (movement, source) in recording.movements.enumerated() {
            var kept: [Note] = []
            for var note in source.notes ?? [] {
                if let id = note.id, holds(id, in: data) {
                    report.skipped += 1
                    continue
                }
                if let held = waitingPlace(of: note, movement: movement, key: recording.key, in: data) {
                    let old = data.unplaced[held.recording].movements[held.movement].notes?[held.note]
                    if held.movement == movement, let old, sameContent(old, note) {
                        report.skipped += 1
                        continue
                    }
                    data.unplaced[held.recording].movements[held.movement].notes?.remove(at: held.note)
                    report.updated += 1
                } else {
                    report.unplaced += 1
                }
                note.id = note.id ?? UUID()
                kept.append(note)
            }
            waiting.movements[movement].notes = kept
        }
        data.unplaced.removeAll { $0.noteCount == 0 }
        if waiting.noteCount > 0 { data.unplaced.append(waiting) }
    }

    private static func add(
        _ notes: [Note], to candidate: Candidate, movement: Int, into data: inout DeviceStore.Data,
        report: inout Report
    ) {
        for note in notes {
            let placed = ListeningNote(
                id: note.id ?? UUID(), movement: movement, at: note.at, end: note.end, text: note.text)
            // The ID names the note: the file's text, times and movement replace those on the device.
            if let id = note.id, let found = location(of: id, in: data) {
                if found.key == candidate.id, let held = data.notes[found.key]?[found.position],
                    sameContent(held, placed)
                {
                    report.skipped += 1
                } else if found.key == candidate.id {
                    data.notes[found.key]?[found.position] = placed
                    report.updated += 1
                } else {
                    data.notes[found.key]?.remove(at: found.position)
                    if data.notes[found.key]?.isEmpty == true { data.notes[found.key] = nil }
                    data.notes[candidate.id, default: []].append(placed)
                    report.updated += 1
                }
                continue
            }
            if (data.notes[candidate.id] ?? []).contains(where: { sameContent($0, placed) }) {
                report.skipped += 1
                continue
            }
            data.notes[candidate.id, default: []].append(placed)
            report.added += 1
        }
    }

    private static func holds(_ id: UUID, in data: DeviceStore.Data) -> Bool {
        location(of: id, in: data) != nil
    }

    /// The recording key and the list position of the note with this ID on the device.
    private static func location(of id: UUID, in data: DeviceStore.Data) -> (key: String, position: Int)? {
        for (key, notes) in data.notes {
            if let position = notes.firstIndex(where: { $0.id == id }) { return (key, position) }
        }
        return nil
    }

    /// Where a note of a file waits already: under its ID, or with the same content on the same movement of the same
    /// recording. A note that a person typed into a file has no ID, and the same file can come twice.
    private static func waitingPlace(
        of note: Note, movement: Int, key: String, in data: DeviceStore.Data
    ) -> (recording: Int, movement: Int, note: Int)? {
        var typedAgain: (recording: Int, movement: Int, note: Int)?
        for (recording, waiting) in data.unplaced.enumerated() {
            for (index, held) in waiting.movements.enumerated() {
                for (position, other) in (held.notes ?? []).enumerated() {
                    if let id = note.id, other.id == id { return (recording, index, position) }
                    if waiting.key == key, index == movement, sameContent(other, note) {
                        typedAgain = typedAgain ?? (recording, index, position)
                    }
                }
            }
        }
        return typedAgain
    }

    private static func sameContent(_ one: Note, _ other: Note) -> Bool {
        (one.at, one.end, one.text) == (other.at, other.end, other.text)
    }

    /// A note typed again has another ID and is the same note.
    private static func sameContent(_ one: ListeningNote, _ other: ListeningNote) -> Bool {
        (one.movement, one.at, one.end, one.text) == (other.movement, other.at, other.end, other.text)
    }

    /// The match rules, strongest first: the same recording ID; a track with the MusicBrainz ID of a movement; the
    /// same MusicBrainz work on the same album and year; the same composer, work and album with as many movements.
    private static let rules: [@Sendable (Recording, Candidate) -> Bool] = [
        { recording, candidate in recording.key == candidate.id },
        { recording, candidate in
            let tracks = Set(candidate.tracks.compactMap { $0?.lowercased() })
            return recording.movements.contains { $0.musicBrainz.map { tracks.contains($0.lowercased()) } ?? false }
        },
        { recording, candidate in
            guard let work = recording.work?.musicBrainz?.lowercased() else { return false }
            return work == candidate.workMusicBrainz?.lowercased() && recording.album == candidate.album
                && recording.year == candidate.year
        },
        { recording, candidate in
            guard let work = recording.work else { return false }
            return Backup.same(work.composer, candidate.composer) && Backup.same(work.title, candidate.title)
                && Backup.same(recording.album ?? "", candidate.album)
                && recording.movements.count == candidate.tracks.count
        },
    ]

    /// Whether a recording of a file is this recording of the server.
    static func matches(_ recording: Recording, _ candidate: Candidate) -> Bool {
        rules.contains { $0(recording, candidate) }
    }

    /// Whether a recording of a file names the work of this recording of the server. Two different MusicBrainz IDs are
    /// two different works, also under one title.
    private static func isSameWork(_ recording: Recording, _ candidate: Candidate) -> Bool {
        guard let work = recording.work else { return false }
        if let id = work.musicBrainz, let other = candidate.workMusicBrainz {
            return id.lowercased() == other.lowercased()
        }
        return same(work.composer, candidate.composer) && same(work.title, candidate.title)
    }

    /// The recording of this server for a recording of a file. A stronger rule wins over the order of the list.
    static func match(_ recording: Recording, in candidates: [Candidate]) -> Candidate? {
        for rule in rules {
            if let found = candidates.first(where: { rule(recording, $0) }) { return found }
        }
        return nil
    }

    /// A movement's MusicBrainz ID finds its track. The position decides only when the file or this server has no ID
    /// for the track: two different IDs are two different tracks.
    static func movementIndex(_ movement: Movement, in candidate: Candidate) -> Int? {
        if let found = trackIndex(movement, in: candidate) { return found }
        let index = movement.position - 1
        guard candidate.tracks.indices.contains(index) else { return nil }
        return movement.musicBrainz == nil || candidate.tracks[index] == nil ? index : nil
    }

    private static func trackIndex(_ movement: Movement, in candidate: Candidate) -> Int? {
        guard let id = movement.musicBrainz?.lowercased() else { return nil }
        return candidate.tracks.firstIndex { $0?.lowercased() == id }
    }

    private static func same(_ one: String, _ other: String) -> Bool {
        one.compare(other, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}

// MARK: Settings

/// The settings that a full backup carries, by their `UserDefaults` key. A key outside this list never enters a
/// file and never leaves one: no server answer, no cache, no device limit, no playback position.
enum BackupSettings {
    enum Kind: Sendable {
        case string, bool, double, strings
        /// A value that the app stores as JSON bytes. The file holds it as a JSON object, so that a person can read it.
        case json

        /// The type rule of `#Settings` in the schema.
        func accepts(_ value: JSONValue) -> Bool {
            switch (self, value) {
            case (.string, .string), (.bool, .bool), (.double, .int), (.double, .double), (.json, .object): return true
            case (.strings, .array(let items)):
                return items.allSatisfy { item in
                    if case .string = item { return true }
                    return false
                }
            default: return false
            }
        }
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
        PlaybackSession.movementNumberingKey: .string,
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

    /// A known key whose value has the wrong type breaks the schema. An unknown key is a setting of a newer build.
    static func validate(_ settings: [String: JSONValue]) throws {
        for key in keys.keys.sorted() {
            guard let value = settings[key], let kind = keys[key] else { continue }
            guard kind.accepts(value) else {
                throw BackupError.invalid((["settings"] + BackupShape.path(key)).joined(separator: "."), .form)
            }
        }
    }

    /// Replaces every backed-up setting: a key that the file leaves out goes back to its default.
    static func replace(in defaults: UserDefaults, with settings: [String: JSONValue]) {
        for (key, kind) in keys {
            defaults.removeObject(forKey: key)
            guard let value = settings[key], kind.accepts(value) else { continue }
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
