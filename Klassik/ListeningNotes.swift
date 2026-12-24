import Foundation
import Observation

/// A listening note on one recording: a movement, a time, an optional end and text (ADR 0013).
struct ListeningNote: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    /// The position of the movement in its recording, from 0.
    var movement: Int
    /// Seconds into the movement.
    var at: Double
    /// The end of a span, always after `at`. A note without an end marks one moment.
    var end: Double?
    var text: String
}

/// Where a note sits: a recording and one of its movements.
struct NotePlace: Hashable, Sendable {
    var recording: String
    var movement: Int

    /// The place of each row of a page. A row of a recording page is a movement of that recording. A track of an
    /// album page belongs to the recording of its work on that album, so its notes show on both pages. A track that
    /// the work index does not hold has no place. One pass over the works, because a page asks for all its rows.
    static func places(in recording: WorkIndex.Recording, index: WorkIndex) -> [NotePlace?] {
        guard recording.isAlbum else {
            return recording.songs.indices.map { NotePlace(recording: recording.id, movement: $0) }
        }
        let ids = recording.songs.map(WorkIndex.recordingID(of:))
        let wanted = Set(ids)
        var own: [String: WorkIndex.Recording] = [:]
        for work in index.composers.flatMap(\.works) + index.albumOnlyWorks {
            for candidate in work.recordings where wanted.contains(candidate.id) { own[candidate.id] = candidate }
        }
        return zip(recording.songs, ids).map { song, id -> NotePlace? in
            guard let movement = own[id]?.songs.firstIndex(where: { $0.id == song.id }) else { return nil }
            return NotePlace(recording: id, movement: movement)
        }
    }
}

extension DeviceStore.Data {
    /// Moves the notes of `workIDNotes` and `exactRoleNotes` to the recording and the movement that hold their track
    /// now. Notes of a recording that the index does not hold wait. A note without a track keeps its place, so no
    /// note is lost.
    mutating func moveNotes(in index: WorkIndex) {
        guard !workIDNotes.isEmpty || !exactRoleNotes.isEmpty else { return }
        var tracks: [String: [Song]] = [:]
        var places: [String: NotePlace] = [:]
        for recording in (index.composers.flatMap(\.works) + index.albumOnlyWorks).flatMap(\.recordings) {
            for (movement, song) in recording.songs.enumerated() {
                var keys: [String] = []
                if let id = song.works?.first?.musicBrainzId {
                    let key = WorkIndex.recordingID(work: WorkKind.musicBrainz.id(id), album: song.albumKey)
                    if workIDNotes.contains(key) { keys.append(key) }
                }
                let key = WorkIndex.exactRoleRecordingID(of: song) ?? recording.id
                if exactRoleNotes.contains(key) { keys.append(key) }
                guard !keys.isEmpty else { continue }
                for key in keys { tracks[key, default: []].append(song) }
                places[song.id] = NotePlace(recording: recording.id, movement: movement)
            }
        }
        // Notes can move to a key that moves its own notes too, so every key gives up its notes before one is placed.
        var taken: [String: [ListeningNote]] = [:]
        for key in tracks.keys {
            workIDNotes.remove(key)
            exactRoleNotes.remove(key)
            taken[key] = notes.removeValue(forKey: key)
        }
        for (key, own) in taken {
            let movements = WorkIndex.movements(tracks[key] ?? [])
            for var note in own {
                var recording = key
                if movements.indices.contains(note.movement), let place = places[movements[note.movement].id] {
                    recording = place.recording
                    note.movement = place.movement
                }
                notes[recording, default: []].append(note)
            }
        }
    }
}

/// A note while the listener writes it in the playing row. It starts at the playing time; "End here"
/// gives it an end. A draft of an existing note starts from that note; "Start here" and "End here" then
/// move its times the same way, and Save replaces the note.
struct NoteDraft: Equatable, Sendable {
    /// The row on the page that the draft belongs to.
    let row: Int
    /// The note that Save replaces. Nil for a new note.
    let editing: UUID?
    private(set) var at: Double
    /// Nil while the note marks one moment. Always after `at`.
    private(set) var end: Double?
    var text = ""

    init(row: Int, at seconds: Double) {
        self.row = row
        editing = nil
        at = Self.whole(seconds)
    }

    init(row: Int, editing note: ListeningNote) {
        self.row = row
        editing = note.id
        let start = Self.whole(note.at)
        at = start
        end = note.end.map(Self.whole).flatMap { $0 > start ? $0 : nil }
        text = note.text
    }

    /// Moves the end to a second. An end on or before the start leaves one moment at that second.
    mutating func end(at seconds: Double) {
        let second = Self.whole(seconds)
        if second > at {
            end = second
        } else {
            at = second
            end = nil
        }
    }

    /// Moves the start to a second. A start on or after the end leaves one moment at that second.
    mutating func start(at seconds: Double) {
        at = Self.whole(seconds)
        if let end, end <= at { self.end = nil }
    }

    /// Takes the text of the field and returns true for the Return key, which saves the note.
    /// The field grows with its text, so Return would insert a line: one typed line break is that key, and the draft
    /// keeps the text without it. A paste keeps its line breaks.
    mutating func typed(_ new: String) -> Bool {
        let old = Array(text)
        let typed = Array(new)
        guard typed.count == old.count + 1 else {
            text = new
            return false
        }
        let at = zip(old, typed).prefix { $0 == $1 }.count
        guard typed[at] == "\n", typed[(at + 1)...].elementsEqual(old[at...]) else {
            text = new
            return false
        }
        return true
    }

    /// The row shows whole seconds, so the note keeps the second that the listener saw.
    private static func whole(_ seconds: Double) -> Double { max(0, seconds.rounded(.down)) }
}

extension NoteDraft {
    /// The note that the draft stands for on the bar. A new note has no id of its own, and one draft is open at a time.
    nonisolated static let newMarkID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))

    /// Only the bar reads it: it draws the time, not the movement.
    nonisolated var note: ListeningNote {
        ListeningNote(id: editing ?? Self.newMarkID, movement: 0, at: at, end: end, text: text)
    }

    /// The draft after a tap on a note's text. One draft is open at a time, so an open draft stays as it is
    /// and its typed text is never lost.
    static func opening(_ note: ListeningNote, row: Int, over open: NoteDraft?) -> NoteDraft {
        open ?? NoteDraft(row: row, editing: note)
    }
}

/// A note that a deletion removed and Undo can put back.
struct RemovedNote: Equatable {
    let note: ListeningNote
    let place: NotePlace
}

/// The notes that the listener deleted and may still undo. A second delete adds to the first: Undo then
/// restores the latest note, and the next Undo the one before it.
struct RemovedNotes: Equatable {
    private var all: [RemovedNote] = []

    /// How many notes were deleted. It only grows, so the Undo banner times from the last delete, not from an Undo.
    private(set) var deletes = 0

    var latest: RemovedNote? { all.last }

    mutating func add(_ note: ListeningNote, at place: NotePlace) {
        all.append(RemovedNote(note: note, place: place))
        deletes += 1
    }

    mutating func takeLatest() -> RemovedNote? { all.popLast() }

    mutating func clear() { all.removeAll() }
}

/// The listening notes of the listener. They stay in the device file (ADR 0013).
@MainActor @Observable
final class ListeningNotes {
    private let file: ListenerFile
    /// A failure of the device file after Save. The draft then stays open.
    private(set) var error: String?

    init(file: ListenerFile) {
        self.file = file
    }

    convenience init(store: DeviceStore?) {
        self.init(file: ListenerFile(store: store))
    }

    /// The notes of one movement, earliest first.
    func notes(at place: NotePlace) -> [ListeningNote] {
        (file.data.notes[place.recording] ?? []).filter { $0.movement == place.movement }
            .sorted { ($0.at, $0.end ?? $0.at) < ($1.at, $1.end ?? $1.at) }
    }

    /// Keeps a draft as a note, or replaces the note that the draft edits. A draft without text keeps nothing and
    /// leaves an edited note as it was. False when the device file refused it.
    @discardableResult
    func save(_ draft: NoteDraft, at place: NotePlace) -> Bool {
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return true }
        var changed = file.data
        if let id = draft.editing {
            guard let index = changed.notes[place.recording]?.firstIndex(where: { $0.id == id }) else { return true }
            changed.notes[place.recording]?[index].at = draft.at
            changed.notes[place.recording]?[index].end = draft.end
            changed.notes[place.recording]?[index].text = text
        } else {
            changed.notes[place.recording, default: []].append(
                ListeningNote(movement: place.movement, at: draft.at, end: draft.end, text: text))
        }
        return write(changed)
    }

    /// Deletes a note. The caller keeps the note to offer `restore`. False when the device file refused it.
    @discardableResult
    func remove(_ note: ListeningNote, at place: NotePlace) -> Bool {
        var changed = file.data
        changed.notes[place.recording]?.removeAll { $0.id == note.id }
        if changed.notes[place.recording]?.isEmpty == true { changed.notes[place.recording] = nil }
        return write(changed)
    }

    /// Puts a deleted note back as it was, with its ID. A note that is already there stays single.
    @discardableResult
    func restore(_ note: ListeningNote, at place: NotePlace) -> Bool {
        var changed = file.data
        guard changed.notes[place.recording]?.contains(where: { $0.id == note.id }) != true else { return true }
        changed.notes[place.recording, default: []].append(note)
        return write(changed)
    }

    private func write(_ changed: DeviceStore.Data) -> Bool {
        do {
            try file.save(changed)
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    /// The lane of each note above the movement's bar, 0 next to the bar. Notes that overlap stack: each
    /// note takes the lowest lane that is free. A mark is `reach` seconds wide at least, so two dots close
    /// together do not cover each other.
    nonisolated static func lanes(_ notes: [ListeningNote], reach: Double) -> [UUID: Int] {
        var ends: [Double] = []
        var lanes: [UUID: Int] = [:]
        let half = max(reach, 0) / 2
        for note in notes.sorted(by: { ($0.at, $0.id.uuidString) < ($1.at, $1.id.uuidString) }) {
            let from = note.at - half
            let to = (note.end ?? note.at) + half
            if let free = ends.firstIndex(where: { $0 < from }) {
                ends[free] = to
                lanes[note.id] = free
            } else {
                lanes[note.id] = ends.count
                ends.append(to)
            }
        }
        return lanes
    }

    /// The marks on the bar while a note is open: the saved notes of the movement with the draft in place. A draft
    /// that edits a note replaces that note's mark, so one mark shows for it. `draft` names the draft's mark.
    nonisolated static func shown(
        _ notes: [ListeningNote], draft: NoteDraft?
    ) -> (notes: [ListeningNote], draft: UUID?) {
        guard let draft else { return (notes, nil) }
        let mark = draft.note
        return (notes.filter { $0.id != mark.id } + [mark], mark.id)
    }

    /// The width of a range mark, in points, from the points of its start and end. Its rounded caps are centred on
    /// both, as specimen player.html `.note-span` draws it, so a range under a point wide still shows its caps.
    nonisolated static func spanWidth(from: Double, to: Double) -> Double {
        max(to - from, 0) + Double(Layout.noteSpan)
    }

    /// The seconds that a note mark covers on a bar `width` points wide. A bar without a width has no reach.
    nonisolated static func reach(width: Double, duration: Double) -> Double {
        width > 0 ? Double(Layout.noteDot) / width * duration : 0
    }

    /// The room above a bar `width` points wide for the lanes of `notes`.
    nonisolated static func room(_ notes: [ListeningNote], duration: Double, width: Double) -> CGFloat {
        let reach = reach(width: width, duration: duration)
        return Layout.noteRoom(lanes: laneCount(lanes(notes, reach: reach)))
    }

    /// The number of lanes that `lanes` uses: 0 for no notes.
    nonisolated static func laneCount(_ lanes: [UUID: Int]) -> Int {
        lanes.values.max().map { $0 + 1 } ?? 0
    }

    /// The note whose mark lies under a tap `x` points along a bar `width` points wide and `rise` points above its
    /// top. Each mark answers within half of `target` from the finger, measured in points across lanes and along the
    /// bar, and the nearest mark wins. So a tap on a dot in a high lane picks that dot, not a span below it that ends
    /// at the same time, and a tap on a span's line picks the span along its full length.
    nonisolated static func note(
        atX x: Double, rise: Double, in notes: [ListeningNote], width: Double, duration: Double
    ) -> ListeningNote? {
        guard width > 0, duration > 0 else { return nil }
        let lanes = lanes(notes, reach: reach(width: width, duration: duration))
        let pitch = -Double(Layout.noteDotTop)
        // The centre of a mark in lane 0, above the top of the bar, as the marks draw it.
        let dot = -Double(Layout.noteDotTop + Layout.noteDot / 2)
        let span = -Double(Layout.noteSpanTop + Layout.noteSpan / 2)
        func point(_ seconds: Double) -> Double { PositionScrub.share(seconds, of: duration) * width }
        func distance(_ note: ListeningNote) -> Double {
            let across = max(0, point(note.at) - x, x - point(note.end ?? note.at))
            let up = rise - (note.end == nil ? dot : span) - pitch * Double(lanes[note.id] ?? 0)
            return (across * across + up * up).squareRoot()
        }
        return notes.map { ($0, distance($0)) }.filter { $0.1 <= target / 2 }.min { $0.1 < $1.1 }?.0
    }

    /// The touch target of a note mark: the height of the touch area of the playback bar, 44 points, as the minimum
    /// hit target of the iOS interface guidelines. The marks are much smaller than a finger.
    nonisolated static let target = Double(Layout.positionBar - 2 * Layout.positionBarInset)

    /// "1:32" for a moment, "1:32–2:12" for a span.
    static func time(of note: ListeningNote) -> String {
        time(at: note.at, end: note.end)
    }

    static func time(at: Double, end: Double?) -> String {
        let start = PlaybackProgress.time(at)
        guard let end else { return start }
        return "\(start)–\(PlaybackProgress.time(end))"
    }
}
