import Foundation

extension Song {
    /// `played` as a date. The server sends nanoseconds; a second is exact enough for "last heard".
    var lastPlayed: Date? {
        guard let played else { return nil }
        guard let dot = played.firstIndex(of: ".") else {
            return try? Date(played, strategy: .iso8601)
        }
        // The server's usual nanosecond timestamp needs no regular expression.
        if played.last == "Z" {
            let fraction = played[played.index(after: dot)..<played.index(before: played.endIndex)]
            if !fraction.isEmpty, fraction.utf8.allSatisfy({ (48...57).contains($0) }) {
                return try? Date(String(played[..<dot]) + "Z", strategy: .iso8601)
            }
        }
        return try? Date(played.replacing(/\.\d+/, with: ""), strategy: .iso8601)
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
