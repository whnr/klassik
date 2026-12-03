import Foundation

/// The work index as a backup file sees it: the description of a recording on export, and the recordings that an
/// import matches notes against.
extension WorkIndex {
    /// The description of a recording ID. A recording that the index does not hold keeps only its ID.
    func backupRecording(_ key: String) -> Backup.Recording {
        for work in composers.lazy.flatMap(\.works) {
            if let recording = work.recordings.first(where: { $0.id == key }) {
                return Backup.Recording(recording, of: work)
            }
        }
        return Backup.Recording(key: key)
    }

    /// Every recording of every work. Notes sit on these, never on a whole album.
    var backupCandidates: [Backup.Candidate] {
        composers.flatMap(\.works).flatMap { $0.recordings.map { Backup.Candidate($0) } }
    }
}

extension Backup.Recording {
    init(_ recording: WorkIndex.Recording, of work: WorkIndex.Work) {
        let movements = recording.songs.map {
            Movement(title: recording.title(of: $0), musicBrainz: $0.trackMusicBrainz)
        }
        self.init(
            key: recording.id,
            work: Work(musicBrainz: Self.musicBrainz(of: recording), composer: work.composer, title: work.title),
            album: recording.album, year: recording.year, performers: recording.performerNames,
            movements: movements)
    }

    static func musicBrainz(of recording: WorkIndex.Recording) -> String? {
        recording.songs.lazy.compactMap { $0.works?.first?.musicBrainzId }.first { !$0.isEmpty }
    }
}

extension Backup.Candidate {
    init(_ recording: WorkIndex.Recording) {
        self.init(
            id: recording.id, workMusicBrainz: Backup.Recording.musicBrainz(of: recording), album: recording.album,
            year: recording.year, tracks: recording.songs.map(\.trackMusicBrainz))
    }
}

extension Song {
    /// Navidrome sends an empty ID for a track without one.
    var trackMusicBrainz: String? { musicBrainzId.flatMap { $0.isEmpty ? nil : $0 } }
}
