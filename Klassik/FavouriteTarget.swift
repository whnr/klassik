import Foundation

/// What a favourite marks (ADR 0013). A recording is its songs, because the server stars each track. A composer or
/// performer is the artist of the server.
enum FavouriteTarget: Hashable, Sendable {
    case songs([String])
    case album(String)
    case artist(Song.Artist)
    /// The ID of a work. The server knows no works, so this favourite stays on the device.
    case work(String)

    /// What an older choice still covers after a newer one. Nil when the newer choice covers all of it.
    func remainder(after newer: FavouriteTarget) -> FavouriteTarget? {
        switch self {
        case .songs(let ids):
            guard case .songs(let replaced) = newer else { return self }
            let rest = ids.filter { !replaced.contains($0) }
            return rest.isEmpty ? nil : .songs(rest)
        case .artist(let artist):
            // The server can change a name, so only the ID counts.
            guard case .artist(let replaced) = newer else { return self }
            return artist.id == replaced.id ? nil : self
        case .album, .work:
            return self == newer ? nil : self
        }
    }
}

extension WorkIndex.Album {
    /// The star stands on the album of the first track. An album of several server albums has another `id`.
    func isFavourite(starred: Set<String>) -> Bool { tracks.first?.albumId.map(starred.contains) == true }
}

extension WorkIndex.Recording {
    /// The favourite of a whole album. Nil when the server gave the album no ID, which a star needs.
    var albumTarget: FavouriteTarget? { isAlbum ? songs.first?.albumId.map(FavouriteTarget.album) : nil }
}
