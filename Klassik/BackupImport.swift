import Foundation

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
        var performers: [String] = []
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
        /// Notes whose recording fits several recordings of this server. They wait in the unplaced list too.
        var unclear = 0
        /// Notes on a movement that the recording does not have. Only an import on a recording page leaves them out.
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
        Self.forgetRivals(in: &data)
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
        return Self.place(recordings, of: recordings, into: &data, candidates: work + server)
    }

    /// A full restore: adds notes, favourite works and recent searches, and replaces the Library rows when the file
    /// holds them. The caller replaces the settings and restores the decisions after it saved the data. Pending star
    /// changes and the scrobble queue are never in a file. The recordings must come from a loaded library; an empty
    /// list places nothing.
    @discardableResult
    func restore(into data: inout DeviceStore.Data, recordings: [Candidate]) throws -> Report {
        guard scope == .device else { throw BackupError.wrongScope(scope) }
        let described = self.recordings ?? []
        let report = Self.place(described, of: described, into: &data, candidates: recordings)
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
        // The list mixes the recordings of several files, so only the stored rivals tell two of them apart.
        return place(waiting, of: [], into: &data, candidates: recordings)
    }

    /// Each note goes to the recording that holds its track. A recording with no clear match, and a movement that
    /// this server lacks, wait in the unplaced list with their description, because a sync or another server can
    /// bring them.
    /// - Parameter file: Every recording of the file that holds `recordings`, also those without notes.
    private static func place(
        _ recordings: [Recording], of file: [Recording], into data: inout DeviceStore.Data, candidates: [Candidate]
    ) -> Report {
        var report = Report()
        let stored = data.unplacedRivals ?? [:]
        var rivalMatches: [String: Match] = [:]
        for recording in recordings where recording.noteCount > 0 {
            var waiting = recording
            let rivals = rivals(of: recording, in: file, stored: stored[recording.key] ?? [])
            var match = match(recording, in: candidates)
            if case .named(let matched) = match {
                let matches = rivals.map { rival in
                    let known = rivalMatches[rival.key] ?? Self.match(rival, in: candidates)
                    rivalMatches[rival.key] = known
                    return (recording: rival, match: known)
                }
                if !isClosest(recording, to: matched, among: matches) { match = .missing }
            }
            if let matched = match.candidate {
                for (position, movement) in recording.movements.enumerated() {
                    guard let notes = movement.notes, !notes.isEmpty else { continue }
                    if let place = place(of: movement, matched: matched, in: candidates) {
                        add(notes, to: place.candidate, movement: place.index, into: &data, report: &report)
                        waiting.movements[position].notes = []
                    }
                }
            }
            wait(waiting, match: match, in: &data, report: &report)
            data.unplacedRivals = (data.unplacedRivals ?? [:]).merging([recording.key: rivals]) { _, new in new }
        }
        forgetRivals(in: &data)
        return report
    }

    /// The other recordings of the same work in the file of a recording, and those that an earlier file named.
    private static func rivals(of recording: Recording, in file: [Recording], stored: [Recording]) -> [Recording] {
        var keys: Set = [recording.key]
        let others = file.filter { nameOneWork(recording, $0) }
        return (others + stored).filter { keys.insert($0.key).inserted }.map { $0.filled(with: []) }
    }

    /// Whether two recordings of files name one work.
    private static func nameOneWork(_ one: Recording, _ other: Recording) -> Bool {
        guard let work = one.work, let name = other.work else { return false }
        let sameID = work.musicBrainz != nil && work.musicBrainz?.lowercased() == name.musicBrainz?.lowercased()
        return sameID || (same(work.composer, name.composer) && same(work.title, name.title))
    }

    /// The rivals that a backup lists beside its recordings with notes. A rival that one of these describes stays
    /// out: on a server with other IDs, the two descriptions of one recording would block its notes. The recording
    /// with notes is then the rival in its place.
    static func rivals(beside described: [Recording], in data: DeviceStore.Data) -> [Recording] {
        var keys = Set(described.map(\.key))
        var listed: [Recording] = []
        for (key, stored) in (data.unplacedRivals ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let waiting = described.first(where: { $0.key == key }) else { continue }
            let others = described.filter { $0.key != key && nameOneWork(waiting, $0) }
            for rival in stored where !others.contains(where: { describes($0, rival) }) {
                if keys.insert(rival.key).inserted { listed.append(rival) }
            }
        }
        return listed
    }

    /// Whether a recording with notes finds its place by name, but not beside this rival: the performers and the
    /// year do not tell the two apart.
    private static func describes(_ recording: Recording, _ rival: Recording) -> Bool {
        let place = Candidate(recording)
        guard nameRules.contains(where: { $0(rival, place) }) else { return false }
        let own = (recording: recording, candidate: place)
        return closest([own]) == 0 && closest([own, (recording: rival, candidate: place)]) == nil
    }

    /// Whether a recording that fits a candidate by name keeps it. One recording here is one recording of a file: a
    /// rival that an ID names wins, then the performers and the year decide. Without a clear one, none gets it.
    private static func isClosest(
        _ recording: Recording, to candidate: Candidate, among rivals: [(recording: Recording, match: Match)]
    ) -> Bool {
        let fitting = rivals.filter { $0.match.candidate?.id == candidate.id }
        let isTaken = fitting.contains { if case .identified = $0.match { true } else { false } }
        if isTaken { return false }
        let pairs =
            [(recording: recording, candidate: candidate)]
            + fitting.map { (recording: $0.recording, candidate: candidate) }
        return fitting.isEmpty || closest(pairs) == 0
    }

    /// Rivals count only as long as notes of their recording wait.
    private static func forgetRivals(in data: inout DeviceStore.Data) {
        let waiting = Set(data.unplaced.map(\.key))
        let rivals = (data.unplacedRivals ?? [:]).filter { waiting.contains($0.key) && !$0.value.isEmpty }
        data.unplacedRivals = rivals.isEmpty ? nil : rivals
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

    /// Keeps the notes of a recording in the unplaced list, except those that the device already holds: these take
    /// the content of the file in place. So does a note that waits already, and it never waits twice.
    private static func wait(
        _ recording: Recording, match: Match, in data: inout DeviceStore.Data, report: inout Report
    ) {
        var waiting = recording
        for (movement, source) in recording.movements.enumerated() {
            var kept: [Note] = []
            for var note in source.notes ?? [] {
                if let id = note.id, let held = location(of: id, in: data),
                    let old = data.notes[held.key]?[held.position]
                {
                    var updated = old
                    (updated.at, updated.end, updated.text) = (note.at, note.end, note.text)
                    // A position counts only on the recording of the note, and only when the server cannot say
                    // which movements it has.
                    if case .missing = match, held.key == recording.key { updated.movement = movement }
                    data.notes[held.key]?[held.position] = updated
                    if sameContent(old, updated) { report.skipped += 1 } else { report.updated += 1 }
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
                } else if case .unclear = match {
                    report.unclear += 1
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
            // The listener can import a waiting note on its recording page. Its old copy would come back at a sync.
            if let id = note.id { stopWaiting(id, in: &data) }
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

    private static func stopWaiting(_ id: UUID, in data: inout DeviceStore.Data) {
        for recording in data.unplaced.indices {
            for movement in data.unplaced[recording].movements.indices {
                data.unplaced[recording].movements[movement].notes?.removeAll { $0.id == id }
            }
        }
        data.unplaced.removeAll { $0.noteCount == 0 }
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

    /// The rules that name one recording, strongest first: the same recording ID; a track with the MusicBrainz ID of
    /// a movement. Two recordings with one track ID hold the same performance, so the first one is right.
    private static let idRules: [@Sendable (Recording, Candidate) -> Bool] = [
        { recording, candidate in recording.key == candidate.id },
        { recording, candidate in
            let tracks = Set(candidate.tracks.compactMap { $0?.lowercased() })
            return recording.movements.contains { $0.musicBrainz.map { tracks.contains($0.lowercased()) } ?? false }
        },
    ]

    /// The rules that several recordings can fit, strongest first: the same MusicBrainz work on the same album and
    /// year; the same composer, work and album with as many movements.
    private static let nameRules: [@Sendable (Recording, Candidate) -> Bool] = [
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
        (idRules + nameRules).contains { $0(recording, candidate) }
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

    /// What this server holds for a recording of a file.
    private enum Match {
        /// The recording ID or a track ID names it.
        case identified(Candidate)
        /// Only the names, the performers or the year name it. Another recording of the file can fit it too.
        case named(Candidate)
        /// Several recordings fit, and neither the performers nor the year name one of them.
        case unclear
        case missing

        var candidate: Candidate? {
            switch self {
            case .identified(let candidate), .named(let candidate): candidate
            case .unclear, .missing: nil
            }
        }
    }

    /// The recording of this server for a recording of a file. A stronger rule wins over the order of the list.
    private static func match(_ recording: Recording, in candidates: [Candidate]) -> Match {
        for rule in idRules {
            if let found = candidates.first(where: { rule(recording, $0) }) { return .identified(found) }
        }
        // The list can name a recording twice: from the page of its work and from the server.
        var seen = Set<String>()
        let candidates = candidates.filter { seen.insert($0.id).inserted }
        for rule in nameRules {
            let fitting = candidates.filter { rule(recording, $0) }
            guard fitting.contains(where: { !isOther(recording, $0) }) else { continue }
            if fitting.count == 1 { return .named(fitting[0]) }
            let pairs = fitting.map { (recording: recording, candidate: $0) }
            return closest(pairs).map { .named(fitting[$0]) } ?? .unclear
        }
        return .missing
    }

    /// The position of the one pair with the same performers. The year decides between several of them, or when the
    /// performers are not known.
    private static func closest(_ pairs: [(recording: Recording, candidate: Candidate)]) -> Int? {
        let performers = pairs.map { hasSamePerformers($0.recording, $0.candidate) }
        let same = pairs.indices.filter { performers[$0] == true }
        if same.count == 1 { return same[0] }
        let open = same.isEmpty ? pairs.indices.filter { performers[$0] == nil } : same
        let sameYear = open.filter { hasSameYear(pairs[$0].recording, pairs[$0].candidate) == true }
        return sameYear.count == 1 ? sameYear[0] : nil
    }

    /// Whether both the performers and the year say that this is another recording under the same names. One of them
    /// alone can differ between two servers: a reissue has another year, and tags spell a performer in many ways.
    private static func isOther(_ recording: Recording, _ candidate: Candidate) -> Bool {
        hasSamePerformers(recording, candidate) == false && hasSameYear(recording, candidate) == false
    }

    /// Nil when one side does not name its performers.
    private static func hasSamePerformers(_ recording: Recording, _ candidate: Candidate) -> Bool? {
        func names(_ performers: [String]) -> Set<String> {
            Set(performers.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) })
        }
        let (one, other) = (names(recording.performers ?? []), names(candidate.performers))
        return one.isEmpty || other.isEmpty ? nil : one == other
    }

    /// Nil when one side does not name its year.
    private static func hasSameYear(_ recording: Recording, _ candidate: Candidate) -> Bool? {
        guard let one = recording.year, let other = candidate.year else { return nil }
        return one == other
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

extension Backup.Candidate {
    /// A recording of a file as the server that wrote it holds it.
    fileprivate init(_ recording: Backup.Recording) {
        self.init(
            id: recording.key, composer: recording.work?.composer ?? "", title: recording.work?.title ?? "",
            workMusicBrainz: recording.work?.musicBrainz, album: recording.album ?? "", year: recording.year,
            performers: recording.performers ?? [], tracks: recording.movements.map(\.musicBrainz))
    }
}
