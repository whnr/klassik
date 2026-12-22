import Foundation
import Testing

@testable import Klassik

/// A work ID does not group a track without a composer. Notes of a device file whose keys still group it must follow
/// their tracks.
@MainActor
struct NoteKeyMoveTests {
    /// A phone that keeps its files over several launches.
    @MainActor
    private final class Phone {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults = UserDefaults(suiteName: "NoteKeyMoveTests.\(UUID().uuidString)")!
        let login = ServerCredentials(
            url: URL(string: "https://notes.test")!, username: UUID().uuidString, password: "x")

        var device: DeviceStore {
            DeviceStore(server: login.url, username: login.username, folder: root.appending(path: "listeners"))
        }

        /// Writes the device file of a build that groups every track of a work ID: one note on each movement.
        func keepOldNotes(_ key: String, _ texts: [String]) throws {
            let notes = texts.enumerated().map { movement, text in
                ["id": UUID().uuidString, "movement": movement, "at": 5, "text": text] as [String: Any]
            }
            let object: [String: Any] = ["favouriteWorks": [String](), "notes": [key: notes]]
            try FileManager.default.createDirectory(
                at: device.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: object).write(to: device.url)
        }

        /// Starts the app on a cached library, without a server.
        func launch(_ songs: [Song]) async throws -> AppModel {
            let cache = root.appending(path: "library.json")
            try LibraryCache(server: login.url, username: login.username, syncedAt: .now, songs: songs)
                .write(to: cache)
            let store = CredentialStore(defaults: defaults)
            try store.save(login)
            let model = AppModel(
                store: store, library: Library(cacheURL: cache, defaults: defaults),
                listener: ListenerData(folder: root.appending(path: "listeners")), defaults: defaults,
                trackStore: TrackStore(
                    cacheFolder: root.appending(path: "tracks"), downloadFolder: root.appending(path: "downloads"),
                    defaults: defaults))
            await model.library.load(for: login)
            try #require(model.library.songs.count == songs.count)
            return model
        }

        func clear() {
            CredentialStore(defaults: defaults).clear()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private static let oldKey = "mbid:sonata-id|disc"
    private static let uncreditedKey = "work:Unknown Composer|Sonata|disc"

    private func song(_ id: String, track: Int, composer: String?, album: String = "disc") -> Song {
        Song(
            id: id, title: "Track \(track)", album: album, albumId: album, track: track, discNumber: 1,
            duration: 300, genres: [.init(name: "Classical")], displayComposer: composer,
            works: [.init(name: "Sonata", musicBrainzId: "sonata-id")])
    }

    private func texts(_ model: AppModel, _ recording: String, _ movement: Int) -> [String] {
        model.notes.notes(at: NotePlace(recording: recording, movement: movement)).map(\.text)
    }

    @Test func notesOfAnUncreditedRecordingFollowItsKey() async throws {
        let phone = Phone()
        defer { phone.clear() }
        try phone.keepOldNotes(Self.oldKey, ["one", "two"])
        let model = try await phone.launch([song("a", track: 1, composer: nil), song("b", track: 2, composer: nil)])
        #expect(texts(model, Self.uncreditedKey, 0) == ["one"])
        #expect(texts(model, Self.uncreditedKey, 1) == ["two"])
        #expect(try phone.device.load().notes.keys.sorted() == [Self.uncreditedKey])
    }

    /// Credited and uncredited tracks share the ID, so the credited movements get new positions too. The credited key
    /// stays the same, so a second launch must not move its notes again.
    @Test func notesOfAMixedRecordingFollowTheirTracksOnce() async throws {
        let phone = Phone()
        defer { phone.clear() }
        try phone.keepOldNotes(Self.oldKey, ["one", "two", "three", "four"])
        let songs = [
            song("a", track: 1, composer: nil), song("b", track: 2, composer: "Franz Schubert"),
            song("c", track: 3, composer: nil), song("d", track: 4, composer: "Franz Schubert"),
        ]
        let first = try await phone.launch(songs)
        var draft = NoteDraft(row: 0, at: 60)
        draft.text = "new"
        #expect(first.notes.save(draft, at: NotePlace(recording: Self.oldKey, movement: 0)))
        let second = try await phone.launch(songs)
        for model in [first, second] {
            #expect(texts(model, Self.uncreditedKey, 0) == ["one"])
            #expect(texts(model, Self.oldKey, 0) == ["two", "new"])
            #expect(texts(model, Self.uncreditedKey, 1) == ["three"])
            #expect(texts(model, Self.oldKey, 1) == ["four"])
        }
    }

    /// The library can lack a recording for a while, such as when the classical filter keeps its album out.
    @Test func notesWaitUntilTheLibraryHoldsTheirRecording() async throws {
        let phone = Phone()
        defer { phone.clear() }
        try phone.keepOldNotes(Self.oldKey, ["one", "two"])
        let other = song("x", track: 1, composer: nil, album: "other")
        let without = try await phone.launch([other])
        #expect(texts(without, Self.oldKey, 1) == ["two"])

        let with = try await phone.launch([
            other, song("a", track: 1, composer: nil), song("b", track: 2, composer: "Franz Schubert"),
        ])
        #expect(texts(with, Self.uncreditedKey, 0) == ["one"])
        #expect(texts(with, Self.oldKey, 0) == ["two"])
    }

    @Test func aNoteWithoutATrackStaysInTheFile() async throws {
        let phone = Phone()
        defer { phone.clear() }
        try phone.keepOldNotes(Self.oldKey, ["one", "two"])
        let model = try await phone.launch([song("a", track: 1, composer: nil)])
        #expect(texts(model, Self.uncreditedKey, 0) == ["one"])
        #expect(texts(model, Self.oldKey, 1) == ["two"])
    }
}
