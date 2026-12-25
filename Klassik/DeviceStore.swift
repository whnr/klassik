import Foundation
import Observation

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// Listener data belongs to a server and user, even after sign-out (ADR 0013).
struct DeviceStore {
    struct Data: Codable, Equatable {
        var favouriteWorks: Set<String> = []
        /// The album stars as the app shows them, so that they also show without a connection.
        var favouriteAlbums: Set<String> = []
        var favouriteArtists: [Song.Artist] = []
        /// Star changes that the server did not confirm yet, oldest first (ADR 0052).
        var pendingFavourites: [FavouriteChange] = []
        /// Listening notes by recording ID (ADR 0013). The server never sees them.
        var notes: [String: [ListeningNote]] = [:]
        /// The keys of `notes` whose movements still count the tracks without a composer. A key leaves the set when
        /// `moveNotes(in:)` places its notes. The key of the credited tracks stays the same, so without this set a
        /// second pass would move their notes again.
        var workIDNotes: Set<String> = []
        /// The keys of `notes` whose composer and movements still follow the exact role tag `composer`. A key is in
        /// one of the two sets at most, and it leaves this one in the same way.
        var exactRoleNotes: Set<String> = []
        /// Recent searches, newest first. The server never sees them.
        var recentSearches: [RecentSearch] = []
        /// The rows of the Library tab. Nil until the listener sets them up; the tab then shows its default rows.
        var library: LibrarySetup?
        /// Imported recordings with notes that this server does not hold, each with its description. The listener may
        /// sign in to another server, so the import keeps them instead of dropping them.
        var unplaced: [Backup.Recording] = []
        /// For the key of an unplaced recording: the other recordings of its work in its file, without notes. One of
        /// them can be the recording that a sync brings, so the notes of the unplaced one must not go there.
        /// Nil without rivals, so that the file of a listener without them keeps the form of older releases.
        var unplacedRivals: [String: [Backup.Recording]]?

        /// Keeps one change for each target: the server must get the newest choice.
        mutating func queue(_ change: FavouriteChange) {
            pendingFavourites = pendingFavourites.compactMap { $0.remainder(after: change) }
            pendingFavourites.append(change)
        }

        /// Marks or unmarks a target on the device. Song stars live in the library, which reads them from the queue.
        mutating func mark(_ target: FavouriteTarget, isSet: Bool) {
            switch target {
            case .songs: break
            case .album(let id):
                if isSet { favouriteAlbums.insert(id) } else { favouriteAlbums.remove(id) }
            case .artist(let artist):
                favouriteArtists.removeAll { $0.id == artist.id }
                if isSet { favouriteArtists.append(artist) }
            case .work(let id):
                if isSet { favouriteWorks.insert(id) } else { favouriteWorks.remove(id) }
            }
        }
    }

    /// A star or unstar that waits for the server.
    struct FavouriteChange: Equatable, Identifiable {
        let id: UUID
        private(set) var target: FavouriteTarget
        let isSet: Bool

        /// Nil when the server has nothing to star: a work, or a recording without songs.
        init?(target: FavouriteTarget, isSet: Bool) {
            switch target {
            case .songs(let ids): guard !ids.isEmpty else { return nil }
            case .album, .artist: break
            case .work: return nil
            }
            id = UUID()
            self.target = target
            self.isSet = isSet
        }

        /// What still waits after a newer change. Nil when the newer change covers all of it.
        func remainder(after newer: FavouriteChange) -> FavouriteChange? {
            guard let rest = target.remainder(after: newer.target) else { return nil }
            var change = self
            change.target = rest
            return change
        }
    }

    let url: URL

    /// The folder of the device files of every server and user.
    static let folder = URL.applicationSupportDirectory.appending(path: "listeners")

    init(server: URL, username: String, folder: URL = DeviceStore.folder) {
        let identity = [server.absoluteString, username]
        let bytes = (try? JSONEncoder().encode(identity)) ?? Foundation.Data()
        let key = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        url = folder.appending(path: "\(key).json")
    }

    /// Removes the key `recordingOrder`, which older builds stored. Other keys stay as they are. A file that
    /// does not parse stays untouched, so a damaged file is never replaced.
    func removeLegacyOrder() throws {
        guard FileManager.default.fileExists(atPath: url.path),
            var object = try JSONSerialization.jsonObject(with: Foundation.Data(contentsOf: url)) as? [String: Any],
            object.removeValue(forKey: "recordingOrder") != nil
        else { return }
        try JSONSerialization.data(withJSONObject: object).write(to: url, options: .atomic)
    }

    func load() throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path) else { return Data() }
        return try JSONDecoder().decode(Data.self, from: Foundation.Data(contentsOf: url))
    }

    func save(_ data: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(data).write(to: url, options: .atomic)
    }

    func delete() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}

/// Released builds store this form, with `songs` in every change, so a new case must not change it.
extension DeviceStore.FavouriteChange: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, songs, album, artist, isSet
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        isSet = try values.decode(Bool.self, forKey: .isSet)
        if let artist = try values.decodeIfPresent(Song.Artist.self, forKey: .artist) {
            target = .artist(artist)
        } else if let album = try values.decodeIfPresent(String.self, forKey: .album) {
            target = .album(album)
        } else {
            target = .songs(try values.decode([String].self, forKey: .songs))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(isSet, forKey: .isSet)
        var songs: [String] = []
        switch target {
        case .songs(let ids): songs = ids
        case .album(let album): try values.encode(album, forKey: .album)
        case .artist(let artist): try values.encode(artist, forKey: .artist)
        case .work: break  // `init(target:isSet:)` refuses a work.
        }
        try values.encode(songs, forKey: .songs)
    }
}

extension DeviceStore.Data {
    /// A file from an older build has no album stars, no queue, no notes, no recent searches, no Library rows and no
    /// unplaced notes or rivals. Without `workIDNotes`, every note under a work ID can count tracks without a
    /// composer. Without `exactRoleNotes`, every other note can be under the ID of the exact role tag.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        favouriteWorks = try values.decode(Set<String>.self, forKey: .favouriteWorks)
        favouriteAlbums = try values.decodeIfPresent(Set<String>.self, forKey: .favouriteAlbums) ?? []
        favouriteArtists = try values.decodeIfPresent([Song.Artist].self, forKey: .favouriteArtists) ?? []
        pendingFavourites =
            try values.decodeIfPresent([DeviceStore.FavouriteChange].self, forKey: .pendingFavourites) ?? []
        notes = try values.decodeIfPresent([String: [ListeningNote]].self, forKey: .notes) ?? [:]
        workIDNotes =
            try values.decodeIfPresent(Set<String>.self, forKey: .workIDNotes)
            ?? Set(notes.keys.filter { WorkKind(id: $0) == .musicBrainz })
        exactRoleNotes =
            try values.decodeIfPresent(Set<String>.self, forKey: .exactRoleNotes)
            ?? Set(notes.keys).subtracting(workIDNotes)
        recentSearches = try values.decodeIfPresent([RecentSearch].self, forKey: .recentSearches) ?? []
        library = try values.decodeIfPresent(LibrarySetup.self, forKey: .library)
        unplaced = try values.decodeIfPresent([Backup.Recording].self, forKey: .unplaced) ?? []
        unplacedRivals = try values.decodeIfPresent([String: [Backup.Recording]].self, forKey: .unplacedRivals)
    }
}

/// The one copy of the device file in memory. Every module that keeps listener data writes through it, so that no
/// module writes an old copy over the data of another.
@MainActor @Observable
final class ListenerFile {
    private(set) var data = DeviceStore.Data()
    /// A file that does not load refuses every write, so a damaged file is never replaced.
    private(set) var loadError: String?
    private let store: DeviceStore?
    /// A file without a store lives in memory only: nobody is signed in.
    var isOnDevice: Bool { store != nil }

    init(store: DeviceStore?) {
        self.store = store
        do {
            try store?.removeLegacyOrder()
            data = try store?.load() ?? DeviceStore.Data()
        } catch { loadError = error.localizedDescription }
    }

    /// Writes the file, then keeps the change in memory.
    func save(_ changed: DeviceStore.Data) throws {
        if let loadError { throw Unreadable(message: loadError) }
        guard changed != data else { return }
        try store?.save(changed)
        data = changed
    }

    /// Delete Listening Data: removes the file and starts empty. It also clears a load failure, because the damaged
    /// file is gone.
    func delete() throws {
        try store?.delete()
        data = DeviceStore.Data()
        loadError = nil
    }

    struct Unreadable: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }
}

/// The device file of the listener who is signed in. Sign-out keeps the file; only Delete Listening Data removes it
/// (ADR 0013).
@MainActor
final class ListenerData {
    private let folder: URL
    private(set) var store: DeviceStore?
    private(set) var file = ListenerFile(store: nil)

    init(folder: URL = DeviceStore.folder) {
        self.folder = folder
    }

    /// Opens the file of this server and user, or no file when nobody is signed in.
    @discardableResult
    func attach(_ credentials: ServerCredentials?) -> ListenerFile {
        store = credentials.map { DeviceStore(server: $0.url, username: $0.username, folder: folder) }
        file = ListenerFile(store: store)
        return file
    }

    /// Removes the file of this server and user. The files of other servers and users stay.
    func delete() throws {
        try file.delete()
    }
}
