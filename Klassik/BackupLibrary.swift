import Foundation

/// The work index as a data file sees it: the description of a recording on export, and the recordings that an
/// import matches notes against.
extension WorkIndex {
    /// The description of a recording ID. A recording that the index does not hold keeps only its ID.
    func backupRecording(_ key: String) -> Backup.Recording {
        for work in composers.flatMap(\.works) + albumOnlyWorks {
            if let recording = work.recordings.first(where: { $0.id == key }) {
                return Backup.Recording(recording, of: work)
            }
        }
        return Backup.Recording(key: key, movements: [])
    }

    /// Every recording of every work. Notes sit on these, never on a whole album.
    var backupCandidates: [Backup.Candidate] {
        (composers.flatMap(\.works) + albumOnlyWorks).flatMap { work in
            work.recordings.map { Backup.Candidate($0, of: work) }
        }
    }
}

extension Backup.Recording {
    /// Every movement with its position, title, duration and MusicBrainz ID, and the facts that identify the work
    /// and the recording. A value that would break the schema stays out.
    init(_ recording: WorkIndex.Recording, of work: WorkIndex.Work) {
        let movements = recording.songs.enumerated().map { index, song in
            Backup.Movement(
                position: index + 1, title: recording.title(of: song), duration: song.duration.map(Double.init),
                musicBrainz: Backup.musicBrainz(song.musicBrainzId), notes: [])
        }
        let durations = recording.songs.compactMap(\.duration)
        let hasWork = Self.isText(work.composer) && Self.isText(work.title)
        self.init(
            key: recording.id,
            work: hasWork
                ? Work(
                    composer: work.composer, title: work.title,
                    musicBrainz: Backup.musicBrainz(Self.workMusicBrainz(of: recording)))
                : nil,
            album: recording.album.isEmpty ? nil : recording.album,
            year: recording.year.flatMap { (1...9999).contains($0) ? $0 : nil },
            performers: recording.performerNames.filter(Self.isText),
            duration: durations.count == recording.songs.count ? Double(durations.reduce(0, +)) : nil,
            movements: movements)
    }

    static func workMusicBrainz(of recording: WorkIndex.Recording) -> String? {
        recording.songs.lazy.compactMap { $0.works?.first?.musicBrainzId }.first { !$0.isEmpty }
    }

    private static func isText(_ text: String) -> Bool {
        (try? Backup.text(text, at: "")) != nil
    }
}

extension Backup.Candidate {
    init(_ recording: WorkIndex.Recording, of work: WorkIndex.Work) {
        self.init(
            id: recording.id, composer: work.composer, title: work.title,
            workMusicBrainz: Backup.Recording.workMusicBrainz(of: recording), album: recording.album,
            year: recording.year, tracks: recording.songs.map(\.trackMusicBrainz))
    }
}

extension Song {
    /// Navidrome sends an empty ID for a track without one.
    var trackMusicBrainz: String? { musicBrainzId.flatMap { $0.isEmpty ? nil : $0 } }
}
