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
