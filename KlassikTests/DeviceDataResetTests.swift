import Foundation
import Security
import Synchronization
import Testing

@testable import Klassik

@MainActor
struct DeviceDataResetTests {
    private struct Phone {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let domain = "DeviceDataResetTests.\(UUID().uuidString)"
        let service = "DeviceDataResetTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let cookies: HTTPCookieStorage
        let urlCache: URLCache

        init() throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            cookies = try #require(URLSessionConfiguration.ephemeral.httpCookieStorage)
            urlCache = URLCache(
                memoryCapacity: 64 * 1024, diskCapacity: 0, directory: root.appending(path: "url-cache"))
        }

        var reset: DeviceDataReset {
            DeviceDataReset(
                support: root.appending(path: "support"), caches: root.appending(path: "cache"),
                temporary: root.appending(path: "temporary"), documents: root.appending(path: "documents"),
                defaults: defaults, domain: domain,
                deletePasswords: { [service] in try CredentialStore.deleteAllPasswords(service: service) },
                cookies: cookies, urlCache: urlCache)
        }

        func clean() {
            defaults.removePersistentDomain(forName: domain)
            try? CredentialStore.deleteAllPasswords(service: service)
            try? FileManager.default.removeItem(at: root)
        }

        func write(_ name: String, in folder: URL) throws {
            try JSONFile.write(true, to: folder.appending(path: name))
        }

        func expectEmpty() throws {
            for folder in reset.folders where FileManager.default.fileExists(atPath: folder.path()) {
                #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()).isEmpty)
            }
            #expect(defaults.persistentDomain(forName: domain)?.isEmpty != false)
            #expect(cookies.cookies?.isEmpty != false)
            expectNoPasswords()
        }

        func expectNoPasswords() {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
            ]
            #expect(SecItemCopyMatching(query as CFDictionary, nil) == errSecItemNotFound)
        }
    }

    private func login(_ name: String) throws -> ServerCredentials {
        ServerCredentials(
            url: try #require(URL(string: "https://music.example.org")), username: name, password: "fixture")
    }

    private func item() -> QueueItem {
        let song = Song(id: "a", title: "Movement", duration: 600, suffix: "mp3")
        let recording = WorkIndex.Recording(id: "recording", album: "Album", songs: [song])
        let work = WorkIndex.Work(
            id: "work", title: "Work", composer: "Fixture", isTagged: true, recordings: [recording])
        return QueueItem(work: work, recording: recording)
    }

    @Test func retainedAccountsDisappearOnlyWithDeviceReset() async throws {
        let phone = try Phone()
        defer { phone.clean() }
        let reset = phone.reset
        let store = CredentialStore(defaults: phone.defaults, service: phone.service)
        #expect(!store.hasStoredAccounts)

        for name in ["first", "second"] {
            let login = try login(name)
            try store.save(login)
            let listener = DeviceStore(
                server: login.url, username: login.username,
                folder: reset.support.appending(path: DeviceStore.folder.lastPathComponent))
            try listener.save(DeviceStore.Data(favouriteWorks: ["work"]))
            store.clear()
            #expect(store.load() == nil)
            #expect(store.hasStoredAccounts)
        }

        try reset.begin()
        try await reset.finish()
        #expect(!store.hasStoredAccounts)
        try phone.expectEmpty()
    }

    @Test func resetRemovesEveryAccountAndEveryStore() async throws {
        let phone = try Phone()
        defer { phone.clean() }
        let reset = phone.reset
        for setting in Setting.allCases { phone.defaults.set(true, forKey: setting.rawValue) }
        phone.defaults.set("new setting", forKey: "future.setting")
        let cookie = try #require(
            HTTPCookie(properties: [
                .name: "player", .value: "fixture", .domain: "music.example.org", .path: "/",
            ]))
        phone.cookies.setCookie(cookie)
        #expect(phone.cookies.cookies?.contains(where: { $0.name == cookie.name && $0.value == cookie.value }) == true)
        let url = try #require(URL(string: "https://music.example.org/cache"))
        let request = URLRequest(url: url)
        let response = try #require(
            HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: ["Cache-Control": "max-age=3600"]))
        phone.urlCache.storeCachedResponse(CachedURLResponse(response: response, data: Data([1])), for: request)
        #expect(phone.urlCache.cachedResponse(for: request) != nil)
        let store = CredentialStore(defaults: phone.defaults, service: phone.service)
        var histories: [PlaybackHistory] = []
        var favourites: [(RecordingOrder, FavouriteFixture)] = []
        var servers: [InMemoryServer] = []
        for name in ["first", "second"] {
            let login = try login(name)
            try store.save(login)
            let listener = DeviceStore(
                server: login.url, username: login.username,
                folder: reset.support.appending(path: DeviceStore.folder.lastPathComponent))
            var data = DeviceStore.Data(
                favouriteWorks: ["work"],
                notes: ["recording": [ListeningNote(movement: 0, at: 12, text: "Horns")]])
            let change = try #require(DeviceStore.FavouriteChange(target: .songs(["a"]), isSet: true))
            data.queue(change)
            data.unplaced = [
                Backup.Recording(
                    key: "missing",
                    movements: [
                        Backup.Movement(position: 1, title: "Movement", notes: [Backup.Note(at: 3, text: "Flute")])
                    ])
            ]
            try listener.save(data)
            let favouriteServer = FavouriteFixture()
            let order = RecordingOrder(
                library: Library(cacheURL: reset.support.appending(path: "library.json"), defaults: phone.defaults),
                store: listener, server: favouriteServer)
            favourites.append((order, favouriteServer))
            phone.defaults.set(true, forKey: Setting.classicalFilterSet.key(of: login))

            let server = InMemoryServer(listeningDataKey: SubsonicClient(credentials: login).listeningDataKey)
            await server.setFailure(true)
            let history = PlaybackHistory(server: server, defaults: phone.defaults)
            history.save(items: [item()], movement: 0, position: 240)
            history.hear(item: item(), movement: 0, position: 240, duration: 600, enabled: true)
            await history.flush()
            #expect(history.hasPendingQueue)
            histories.append(history)
            servers.append(server)
        }

        for name in [
            "library.json", "covers/one.json", "enrichment.json", "person-facts.json", "downloads/a.mp3",
            "downloads-incoming/a.mp3", "downloads.json", "pending-downloads.json", "future-store/state.json",
        ] {
            try phone.write(name, in: reset.support)
        }
        for name in ["tracks/a.mp3", "pictures/a", "album-art/a", "Portraits/a"] {
            try phone.write(name, in: reset.caches)
        }
        try phone.write("backup/export.yml", in: reset.temporary)
        try phone.write("future-documents/data", in: reset.documents)
        try phone.write("delete-all-data.json", in: reset.documents)
        try phone.write("exported.yml", in: phone.root)
        #expect(reset.loss() == DeviceDataReset.Loss(notes: 4, plays: 2))

        try reset.begin()
        for history in histories { history.retire() }
        for (order, _) in favourites { order.retire() }
        try await reset.finish()

        for (history, server) in zip(histories, servers) {
            await server.setFailure(false)
            history.save(items: [item()], movement: 0, position: 0)
            history.retryScrobbles()
            await history.retryQueue()
            await history.flush()
            #expect(await server.savedQueues.isEmpty)
            #expect(await server.scrobbles.isEmpty)
        }
        for (order, server) in favourites {
            await order.refresh()
            #expect(await server.writes.isEmpty)
        }
        try phone.expectEmpty()
        #expect(phone.urlCache.cachedResponse(for: request) == nil)
        #expect(try !reset.isPending())
        #expect(FileManager.default.fileExists(atPath: phone.root.appending(path: "exported.yml").path()))
    }

    @Test func retiredModelCannotWriteDeviceData() async throws {
        let phone = try Phone()
        defer { phone.clean() }
        let reset = phone.reset
        let store = CredentialStore(defaults: phone.defaults, service: phone.service)
        let login = try login("first")
        try store.save(login)
        phone.defaults.set(true, forKey: Setting.staysOffline.rawValue)
        let listeners = reset.support.appending(path: DeviceStore.folder.lastPathComponent)
        let pictures = ImageStore(folder: reset.caches.appending(path: "pictures"))
        let art = ImageStore(folder: reset.caches.appending(path: "album-art"))
        let noFacts: Web.Fetch = { _ in .init(data: Data(), status: 404) }
        let model = AppModel(
            store: store,
            library: Library(cacheURL: reset.support.appending(path: "library.json"), defaults: phone.defaults),
            listener: ListenerData(folder: listeners), defaults: phone.defaults,
            trackStore: TrackStore(
                cacheFolder: reset.caches.appending(path: "tracks"),
                downloadFolder: reset.support.appending(path: "downloads"), defaults: phone.defaults),
            albumCovers: AlbumCovers(store: art, folder: reset.support.appending(path: "covers")),
            enrichment: Enrichment(
                musicBrainz: MusicBrainz(fetch: noFacts, pacer: Pacer(interval: 0)),
                wikidata: Wikidata(fetch: noFacts, pacer: Pacer(interval: 0)),
                cacheURL: reset.support.appending(path: "enrichment.json")),
            people: PersonFactsStore(
                service: PersonFactsService(fetch: noFacts, pacer: WikimediaPacer(interval: .zero)),
                cacheURL: reset.support.appending(path: "people.json")),
            pictures: pictures, albumArt: art, sampleServer: nil, nowPlaying: RecordingNowPlaying(), remoteCommands: nil
        )
        #expect(model.credentials == login)
        let place = NotePlace(recording: "recording", movement: 0)
        var draft = NoteDraft(row: 0, at: 5)
        draft.text = "Before reset"
        #expect(model.notes.save(draft, at: place))
        model.chronology.keep(.init(level: .overview))
        #expect(await pictures.store(Data([1]), for: "portrait"))
        try reset.begin()
        await model.retire()
        try await reset.finish()

        draft.text = "Late edit"
        #expect(!model.notes.save(draft, at: place))
        model.staysOffline = false
        model.chronology.keep(.init(level: .composer, composer: "Bach"))
        #expect(!(await pictures.store(Data([2]), for: "portrait")))
        #expect(!(await art.store(Data([2]), for: "cover")))
        try phone.expectEmpty()
    }

    @Test func aFailedRemovalKeepsTheMarkerAndTheNextLaunchCompletesIt() async throws {
        let phone = try Phone()
        defer { phone.clean() }
        var reset = phone.reset
        try phone.write("library.json", in: reset.support)
        try phone.write("pictures/one", in: reset.caches)
        try phone.write("another-cache", in: reset.caches)
        try phone.write("temporary-file", in: reset.temporary)
        try phone.write("document", in: reset.documents)
        try phone.write("com.apple.nsurlsessiond/transfer", in: reset.caches)
        try CredentialStore(defaults: phone.defaults, service: phone.service).save(login("first"))
        phone.defaults.set(true, forKey: Setting.showsTaps.rawValue)
        let file = reset.caches.appending(path: "pictures")
        reset.remove = { target in
            if target.lastPathComponent == file.lastPathComponent {
                throw CocoaError(.fileWriteNoPermission)
            }
            try JSONFile.remove(target)
        }
        try reset.begin()
        await #expect(throws: CocoaError.self) { try await reset.finish() }
        #expect(try reset.isPending())
        #expect(FileManager.default.fileExists(atPath: file.path()))
        #expect(!FileManager.default.fileExists(atPath: reset.support.appending(path: "library.json").path()))
        #expect(!FileManager.default.fileExists(atPath: reset.caches.appending(path: "another-cache").path()))
        #expect(!FileManager.default.fileExists(atPath: reset.temporary.appending(path: "temporary-file").path()))
        #expect(!FileManager.default.fileExists(atPath: reset.documents.appending(path: "document").path()))
        #expect(phone.defaults.persistentDomain(forName: phone.domain)?.isEmpty != false)
        phone.expectNoPasswords()
        let systemFile = reset.caches.appending(path: "com.apple.nsurlsessiond/transfer")
        #expect(FileManager.default.fileExists(atPath: systemFile.path()))

        // A new instance has no in-memory state from the interrupted reset.
        let relaunched = phone.reset
        #expect(try relaunched.isPending())
        try await relaunched.finish()
        #expect(FileManager.default.fileExists(atPath: systemFile.path()))
        try JSONFile.remove(systemFile.deletingLastPathComponent())
        try phone.expectEmpty()
        #expect(try !relaunched.isPending())
    }

    @Test func aResetInterruptedBeforePreferencesAreRemovedResumes() async throws {
        let phone = try Phone()
        defer { phone.clean() }
        let reset = phone.reset
        try phone.write("library.json", in: reset.support)
        try phone.write("tracks/a.mp3", in: reset.caches)
        phone.defaults.set(true, forKey: Setting.showsTaps.rawValue)
        try reset.begin()
        try JSONFile.remove(reset.support.appending(path: "library.json"))

        let relaunched = phone.reset
        #expect(try relaunched.isPending())
        try await relaunched.finish()
        try phone.expectEmpty()
        #expect(try !relaunched.isPending())
    }

    @Test func aDamagedListenerFileDoesNotPreventDeletion() async throws {
        let phone = try Phone()
        defer { phone.clean() }
        let reset = phone.reset
        try phone.write("listeners/damaged.json", in: reset.support)
        #expect(reset.loss().incomplete)
        try reset.begin()
        try await reset.finish()
        try phone.expectEmpty()
    }

    @Test func aLateLookupCannotWriteAfterReset() async throws {
        let phone = try Phone()
        defer { phone.clean() }
        let reset = phone.reset
        let hold = HeldSleep()
        let first = Mutex(true)
        let stub = PersonStub([
            ("ids=Q1339", PersonStub.entity("Q1339", label: "Bach", description: nil))
        ])
        let people = PersonFactsStore(
            service: PersonFactsService(
                fetch: { request in
                    let waits = first.withLock { value in
                        let wasFirst = value
                        value = false
                        return wasFirst
                    }
                    if waits { await hold.sleep(.seconds(1)) }
                    return try await stub.fetch(request)
                }, pacer: WikimediaPacer(interval: .zero)),
            cacheURL: reset.support.appending(path: "person-facts.json"))
        let lookup = Task { await people.refresh("Q1339") }
        #expect(await hold.next() == 1)

        try reset.begin()
        await people.retire()
        try await reset.finish()
        hold.end()
        #expect(await lookup.value)
        await people.saved()
        try phone.expectEmpty()
    }

    @Test func anActiveDownloadCannotPublishAfterReset() async throws {
        let phone = try Phone()
        defer { phone.clean() }
        let reset = phone.reset
        let hold = HeldSleep()
        let temporary = reset.temporary.appending(path: "incoming")
        try FileManager.default.createDirectory(at: reset.temporary, withIntermediateDirectories: true)
        let tracks = TrackStore(
            cacheFolder: reset.caches.appending(path: "tracks"),
            downloadFolder: reset.support.appending(path: "downloads"),
            defaults: phone.defaults,
            fetch: { _, _ in
                await hold.sleep(.seconds(1))
                try Data(count: 10).write(to: temporary)
                return temporary
            })
        let server = InMemoryServer()
        tracks.download(item().recording, title: "Work", client: server)
        #expect(await hold.next() == 1)

        try reset.begin()
        await tracks.retire()
        try await reset.finish()
        #expect(!tracks.isRunning)
        #expect(tracks.downloads.isEmpty)
        try phone.expectEmpty()
    }
}
