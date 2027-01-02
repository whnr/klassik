import Foundation

extension Song {
    /// Keep subsecond order for plays that occur close together.
    var lastPlayed: Date? {
        guard let played else { return nil }
        if played.contains(".") {
            return try? Date(played, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        }
        return try? Date(played, strategy: .iso8601)
    }
}

extension WorkIndex.Recording {
    mutating func updatePlay(_ song: Song) {
        guard let position = songs.firstIndex(where: { $0.id == song.id }) else { return }
        var changed = songs[position]
        changed.playCount = song.playCount
        changed.played = song.played
        songs[position] = changed
    }

    /// Heard when more than half the movements have a play count. The index includes local plays that wait for
    /// the server snapshot. Scrobbles off leaves no new plays.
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
        Self.heardRecordings(of: tracks).compactMap { $0.compactMap(\.lastPlayed).max() }.max()
    }
}
