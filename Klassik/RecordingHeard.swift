import Foundation

extension Song {
    /// `played` as a date. The server sends nanoseconds; a second is exact enough for "last heard".
    var lastPlayed: Date? {
        guard let played else { return nil }
        return try? Date(played.replacing(/\.\d+/, with: ""), strategy: .iso8601)
    }
}

extension WorkIndex.Recording {
    /// Heard when more than half the movements have a server play count. The server counts a play only when the
    /// listener heard the track, so Scrobbles off leaves no new plays and this keeps showing the server state.
    var isHeard: Bool {
        let played = songs.filter { ($0.playCount ?? 0) > 0 }.count
        return played * 2 > songs.count
    }

    /// The newest `played` of the tracks.
    var lastHeard: Date? { songs.compactMap(\.lastPlayed).max() }
}

extension WorkIndex.Album {
    /// The newest play of its heard recordings. Its own tracks give the recordings, so no page looks an album up in
    /// the index.
    var lastHeard: Date? {
        heardRecordings.compactMap { $0.compactMap(\.lastPlayed).max() }.max()
    }

    /// Heard when one of its recordings is, as a composer is.
    var isHeard: Bool { !heardRecordings.isEmpty }

    private var heardRecordings: [[Song]] {
        Dictionary(grouping: tracks, by: WorkIndex.workKey).values
            .filter { songs in songs.filter { ($0.playCount ?? 0) > 0 }.count * 2 > songs.count }
    }
}
