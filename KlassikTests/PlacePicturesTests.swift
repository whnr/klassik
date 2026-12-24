import Foundation
import Testing
import UIKit

@testable import Klassik

@MainActor private final class Counter {
    var count = 0
}

@MainActor
struct PlacePicturesTests {
    private func look(
        _ style: UIUserInterfaceStyle = .light, showsTimeline: Bool = false, boldText: Bool = false
    ) -> PlacePictures.Look {
        PlacePictures.Look(
            style: style, contrast: .normal, textSize: .large, side: .right, accent: .claret,
            showsTimeline: showsTimeline, boldText: boldText)
    }

    private func page() throws -> UIView {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        return try #require(scene.windows.first?.rootViewController?.view)
    }

    @Test func aPlaceKeepsItsPictureUntilTheLookChanges() throws {
        let page = try page()
        let content = PlacePictures.Content(indexVersion: 1, starredSongs: [], listenerRevision: UUID())
        var pictures = PlacePictures()
        #expect(pictures.picture(of: .library, look: look(), content: content) == nil)
        pictures.take(of: page, place: .library, look: look(), content: content)
        let picture = try #require(pictures.picture(of: .library, look: look(), content: content))
        #expect(picture.bounds.size == page.bounds.size)
        #expect(pictures.picture(of: .search, look: look(), content: content) == nil)
        #expect(
            pictures.picture(of: .library, look: look(.dark), content: content) == nil,
            "A light picture shows in a dark app")
        #expect(
            pictures.picture(of: .library, look: look(showsTimeline: true), content: content) == nil,
            "The page jumps beside the timeline")
        #expect(pictures.picture(of: .library, look: look(boldText: true), content: content) == nil)
        pictures.removeAll()
        #expect(pictures.picture(of: .library, look: look(), content: content) == nil)
    }

    @Test func aContentChangeRefusesThePicture() async throws {
        let page = try page()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = CredentialStore(defaults: defaults)
        defer {
            store.clear()
            try? FileManager.default.removeItem(at: root)
        }
        let listener = ListenerData(folder: root.appending(path: "listeners"))
        let model = try await launch(root: root, defaults: defaults, store: store, listener: listener)
        let removals = Counter()
        model.listeningDataDeleted = { removals.count += 1 }

        /// Takes a picture, makes the change and tells if the picture still shows.
        func keepsPicture(after change: () throws -> Void) throws -> Bool {
            var pictures = PlacePictures()
            pictures.take(of: page, place: .library, look: look(), content: model.placeContent)
            try change()
            return pictures.picture(of: .library, look: look(), content: model.placeContent) != nil
        }

        let unchanged = try keepsPicture(after: {})
        #expect(unchanged)
        let starred = try keepsPicture(after: { model.library.setStarred(["a"], true) })
        #expect(!starred, "An old star shows")
        let searched = try keepsPicture(after: {
            var data = listener.file.data
            data.recentSearches = [RecentSearch(id: UUID(), text: "Dvořák", conditions: [])]
            try listener.file.save(data)
        })
        #expect(!searched, "Old recent searches show")
        #expect(removals.count == 0)
        let deleted = try keepsPicture(after: { try model.deleteListeningData() })
        #expect(!deleted, "Deleted searches show")
        #expect(removals.count == 1, "The app keeps pictures of deleted data")
        let cleared = try keepsPicture(after: { model.library.clear() })
        #expect(!cleared, "An old index shows")
    }

    /// Starts the app on a cached library, without a server.
    private func launch(
        root: URL, defaults: UserDefaults, store: CredentialStore, listener: ListenerData
    ) async throws -> AppModel {
        let login = ServerCredentials(
            url: try #require(URL(string: "https://music.example.org")), username: "listener", password: "fixture")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cache = root.appending(path: "library.json")
        let song = Song(id: "a", title: "Movement", album: "disc", albumId: "disc", works: [.init(name: "Sonata")])
        try LibraryCache(server: login.url, username: login.username, syncedAt: .now, songs: [song]).write(to: cache)
        try store.save(login)
        let model = AppModel(
            store: store, library: Library(cacheURL: cache, defaults: defaults), listener: listener,
            defaults: defaults,
            trackStore: TrackStore(
                cacheFolder: root.appending(path: "tracks"), downloadFolder: root.appending(path: "downloads"),
                defaults: defaults))
        await model.library.load(for: login)
        try #require(model.library.songs.count == 1)
        return model
    }
}
