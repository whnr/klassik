import Foundation
import Testing
import UIKit

@testable import Klassik

/// Holds the pictures as the controller of the tabs does, so that the app can drop them.
@MainActor private final class Holder {
    var pictures = TabPictures()
}

@MainActor
struct TabPicturesTests {
    private func look(
        _ style: UIUserInterfaceStyle = .light, showsTimeline: Bool = false, boldText: Bool = false
    ) -> TabPictures.Look {
        TabPictures.Look(
            style: style, contrast: .normal, textSize: .large, side: .right, accent: .claret,
            showsTimeline: showsTimeline, boldText: boldText)
    }

    private func page() throws -> UIView {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        return try #require(scene.windows.first?.rootViewController?.view)
    }

    @Test func aTabKeepsItsPictureUntilTheLookChanges() throws {
        let page = try page()
        let content = TabPictures.Content(
            of: .library, page: nil, indexVersion: 1, starredSongs: [], listener: DeviceStore.Data(),
            now: TabPictures.Now())
        var pictures = TabPictures()
        #expect(pictures.picture(of: .library, look: look(), content: content) == nil)
        pictures.take(of: page, tab: .library, look: look(), content: content)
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

    @Test func aNewRecentSearchKeepsThePictureOfAPageWithoutSearches() async throws {
        try await withModel { model, _ in
            let kept = try keepsPicture(of: .library, in: model) { model.recentSearches.commit(text: "Dvořák") }
            #expect(kept, "Back from Search to Library shows an empty page")
            for tab in AppTab.allCases {
                let kept = try keepsPicture(of: tab, page: .composer("Antonín Dvořák"), in: model) {
                    model.recentSearches.commit(text: "Rusalka \(tab)")
                }
                #expect(kept, "Back to a composer page in \(tab) shows an empty page")
            }
            #expect(model.recentSearches.entries.first?.text == "Rusalka search", "The searches were not saved")
        }
    }

    @Test func aNewRecentSearchRefusesThePictureOfSearch() async throws {
        try await withModel { model, _ in
            let kept = try keepsPicture(of: .search, in: model) { model.recentSearches.commit(text: "Dvořák") }
            #expect(!kept, "Old recent searches show")
        }
    }

    @Test func deleteListeningDataDropsAllPictures() async throws {
        try await withModel { model, _ in
            let page = try page()
            let holder = Holder()
            model.listeningDataDeleted = { holder.pictures.removeAll() }
            // The content stays as it was at the picture, so only the removal can drop the pictures.
            let content = model.tabContent(of: .library, page: nil)
            for tab in AppTab.allCases {
                holder.pictures.take(of: page, tab: tab, look: look(), content: content)
            }
            try model.deleteListeningData()
            for tab in AppTab.allCases {
                #expect(
                    holder.pictures.picture(of: tab, look: look(), content: content) == nil,
                    "\(tab) keeps a picture of deleted data")
            }
        }
    }

    @Test func aChangeOfShownContentRefusesThePicture() async throws {
        try await withModel { model, listener in
            let unchanged = try keepsPicture(of: .library, in: model) {}
            #expect(unchanged)
            let starred = try keepsPicture(of: .library, in: model) { model.library.setStarred(["a"], true) }
            #expect(!starred, "An old star shows")
            let work = try keepsPicture(of: .library, page: .composer("Antonín Dvořák"), in: model) {
                try change(listener) { $0.favouriteWorks.insert("work") }
            }
            #expect(!work, "An old favourite work shows")
            let album = try keepsPicture(of: .library, page: .albums(), in: model) {
                try change(listener) { $0.favouriteAlbums.insert("disc") }
            }
            #expect(!album, "An old favourite album shows")
            let person = try keepsPicture(of: .library, page: .performers(), in: model) {
                try change(listener) { $0.favouriteArtists.append(Song.Artist(id: "artist", name: "Rafael Kubelík")) }
            }
            #expect(!person, "An old favourite person shows")
            let rows = try keepsPicture(of: .library, in: model) {
                try change(listener) { $0.library = LibrarySetup(rows: []) }
            }
            #expect(!rows, "Old Library rows show")
            let recording = Page.recording(work: "work", recording: "a")
            let noted = try keepsPicture(of: .library, page: recording, in: model) {
                try change(listener) { $0.notes["a"] = [ListeningNote(movement: 0, at: 1, text: "Oboe")] }
            }
            #expect(!noted, "Old listening notes show")
            let cleared = try keepsPicture(of: .library, in: model) { model.library.clear() }
            #expect(!cleared, "An old index shows")
        }
    }

    /// The picture of a tab is of one page and one moment of the music.
    @Test func anotherPageOrAnotherPlayingWorkRefusesThePicture() {
        func content(_ tab: AppTab, _ page: Page?, _ now: TabPictures.Now) -> TabPictures.Content {
            TabPictures.Content(
                of: tab, page: page, indexVersion: 1, starredSongs: [], listener: DeviceStore.Data(), now: now)
        }
        let before = TabPictures.Now(item: UUID(), movement: 0, playingWork: "sonata")
        let recording = Page.recording(work: "sonata", recording: "a")
        #expect(content(.library, .work("sonata"), before) != content(.library, .work("trio"), before))
        #expect(content(.library, .work("sonata"), before) != content(.library, nil, before))

        var work = before
        work.playingWork = "trio"
        #expect(content(.chronology, nil, before) != content(.chronology, nil, work))
        #expect(content(.library, .composers(), before) == content(.library, .composers(), work))

        var movement = before
        movement.movement = 1
        #expect(content(.library, recording, before) != content(.library, recording, movement))

        var composer = before
        composer.chronology = Chronology.Position(level: .composer, composer: "Antonín Dvořák")
        #expect(content(.chronology, nil, before) != content(.chronology, nil, composer))

        var offline = before
        offline.offline = .offline(.noNetwork)
        #expect(content(.library, .composers(), before) != content(.library, .composers(), offline))
    }

    @Test func aWaitingChangeRefusesThePictureOfAPageThatShowsIt() async throws {
        let star = try #require(DeviceStore.FavouriteChange(target: .songs(["a"]), isSet: true))
        try await withModel { model, listener in
            for page in [Page.settings, .diagnostics, .serverConnection] {
                let queued = try keepsPicture(of: .library, page: page, in: model) {
                    try change(listener) { $0.queue(star) }
                }
                #expect(!queued, "The picture of \(page) does not say that a change waits")
                let sent = try keepsPicture(of: .library, page: page, in: model) {
                    try change(listener) { $0.pendingFavourites = [] }
                }
                #expect(!sent, "The picture of \(page) says that a sent change waits")
            }
        }
    }

    /// Takes a picture, makes the change and tells if the picture still shows.
    private func keepsPicture(
        of tab: AppTab, page top: Page? = nil, in model: AppModel, after change: () throws -> Void
    ) throws -> Bool {
        var pictures = TabPictures()
        pictures.take(of: try page(), tab: tab, look: look(), content: model.tabContent(of: tab, page: top))
        try change()
        return pictures.picture(of: tab, look: look(), content: model.tabContent(of: tab, page: top)) != nil
    }

    private func change(_ listener: ListenerData, _ edit: (inout DeviceStore.Data) -> Void) throws {
        var data = listener.file.data
        edit(&data)
        try listener.file.save(data)
    }

    private func withModel(_ body: (AppModel, ListenerData) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = CredentialStore(defaults: defaults)
        defer {
            store.clear()
            try? FileManager.default.removeItem(at: root)
        }
        let listener = ListenerData(folder: root.appending(path: "listeners"))
        let model = try await launch(root: root, defaults: defaults, store: store, listener: listener)
        try await body(model, listener)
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
