import Foundation
import Testing

@testable import Klassik

/// The sample server as the app model uses it: one tap in, no write out, and the listener data on the iPhone.
@MainActor
struct SampleServerTests {
    private typealias Phone = OnboardingTests.Phone

    /// Every call that may reach the sample server.
    private static let reads: Set = [
        "ping", "getOpenSubsonicExtensions", "getIndexes", "getScanStatus", "search3", "getAlbum",
    ]

    /// A login on a server of its own, with a user of its own in the Keychain. Other listeners left a star, plays and a
    /// queue there.
    private func makeLogin(_ name: String, isSample: Bool) throws -> ServerCredentials {
        URLProtocol.registerClass(MusicServer.self)
        let host = "\(name)-\(UUID().uuidString.lowercased()).test"
        var song = LibraryTests.song(
            "sonata", album: "album-sonata", genre: "Classical", work: "Sonata No. 1", composer: "Ludwig van Beethoven")
        song.duration = 600
        song.starred = "2026-01-01T00:00:00Z"
        song.playCount = 7
        song.played = "2026-01-01T00:00:00Z"
        var second = LibraryTests.song(
            "trio", album: "album-trio", genre: "Classical", work: "Trio No. 1", composer: "Louise Farrenc")
        second.duration = 600
        MusicServer.set(host) {
            $0.songs = [song, second]
            $0.queue = ["sonata"]
        }
        let url = try #require(URL(string: "https://\(host)"))
        return ServerCredentials(url: url, username: "listener-\(UUID().uuidString)", password: "x", isSample: isSample)
    }

    private func calls(_ login: ServerCredentials) -> Set<String> {
        Set(MusicServer.calls(login.url.host() ?? ""))
    }

    /// The playback session keeps the queue in the standard defaults.
    private func forget(_ client: SubsonicClient) {
        for suffix in ["", ".place", ".scrobbles"] {
            UserDefaults.standard.removeObject(forKey: client.listeningDataKey + suffix)
        }
    }

    // MARK: The way in

    @Test func theBuildNeedsAllThreeValues() {
        let all = [
            SampleServer.addressKey: "https://sample.example.org", SampleServer.usernameKey: "listener",
            SampleServer.passwordKey: "x",
        ]
        #expect(SampleServer.login(in: all)?.isSample == true)
        #expect(SampleServer.login(in: all)?.url.absoluteString == "https://sample.example.org")
        #expect(SampleServer.login(in: nil) == nil)
        for key in all.keys {
            #expect(SampleServer.login(in: all.filter { $0.key != key }) == nil)
            #expect(SampleServer.login(in: all.merging([key: ""]) { $1 }) == nil)
        }
    }

    @Test func aBuildWithoutTheLoginOffersNothing() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        #expect(model.sampleServer == nil)
        #expect(await model.trySampleServer() == nil)
        #expect(model.onboarding == .welcome)
    }

    @Test func oneTapLeadsToTheFirstComposer() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        let model = phone.launch(sample: sample)
        #expect(model.onboarding == .welcome)
        #expect(await model.trySampleServer() == nil)
        #expect(model.onboarding == .composer)
        #expect(model.library.index.composers.count == 2)
        // A listener who quits comes back to this step, never to the Classical Filter.
        #expect(phone.launch(sample: sample).onboarding == .composer)

        model.openLibrary()
        #expect(phone.launch(sample: sample).onboarding == nil)
    }

    @Test func aFailureStaysOnWelcomeAndCanBeTriedAgain() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        let host = try #require(sample.url.host())
        let model = phone.launch(sample: sample)
        MusicServer.set(host) { $0.refusesLogin = true }
        #expect(await model.trySampleServer()?.isEmpty == false)
        #expect(model.onboarding == .welcome)

        MusicServer.set(host) {
            $0.refusesLogin = false
            $0.refusesLibrary = true
        }
        #expect(await model.trySampleServer()?.contains("The library is not ready") == true)
        #expect(model.onboarding == .welcome)
        #expect(phone.store.load() == nil)

        MusicServer.set(host) { $0.refusesLibrary = false }
        #expect(await model.trySampleServer() == nil)
        #expect(model.onboarding == .composer)
    }

    // MARK: No write

    /// The client itself refuses, so no caller can forget the rule.
    @Test func theClientRefusesEveryCallThatIsNoKnownRead() async throws {
        let sample = try makeLogin("sample", isSample: true)
        let client = SubsonicClient(credentials: sample)
        let artist = Song.Artist(id: "c", name: "Ludwig van Beethoven")
        await #expect(throws: SampleServer.Refusal.self) {
            try await client.savePlayQueue(ids: ["sonata"], current: "sonata", position: 1)
        }
        await #expect(throws: SampleServer.Refusal.self) {
            try await client.savePlayQueue(ids: [], current: nil, position: 0)
        }
        await #expect(throws: SampleServer.Refusal.self) { try await client.scrobble(id: "sonata", time: .now) }
        for target in [FavouriteTarget.songs(["sonata"]), .album("album-sonata"), .artist(artist)] {
            for isSet in [true, false] {
                await #expect(throws: SampleServer.Refusal.self) { try await client.setStar(target, isSet: isSet) }
            }
        }
        await #expect(throws: SampleServer.Refusal.self) { _ = try await client.getPlayQueue() }
        await #expect(throws: SampleServer.Refusal.self) { _ = try await client.getStarred() }
        // A call that the app gets later stays here too, until the list of the client names it.
        await #expect(throws: SampleServer.Refusal.self) { _ = try await client.get("createPlaylist") }
        #expect(calls(sample).isEmpty)

        // The same calls reach another server, so the test does see a write.
        let own = try makeLogin("own", isSample: false)
        try await SubsonicClient(credentials: own).scrobble(id: "sonata", time: .now)
        #expect(calls(own) == ["scrobble"])
    }

    @Test func aWholeVisitSendsNoWrite() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        let client = SubsonicClient(credentials: sample)
        defer { forget(client) }
        let first = phone.launch(sample: sample)
        #expect(await first.trySampleServer() == nil)
        first.openLibrary()
        await first.start()
        first.sweep.stop()
        // The star, the plays and the queue of other listeners do not show.
        #expect(first.library.starredSongs.isEmpty)
        #expect(first.library.songs.allSatisfy { $0.playCount == nil && $0.played == nil })
        #expect(first.playback.state.item == nil)

        let artist = Song.Artist(id: "c", name: "Louise Farrenc")
        for target in [FavouriteTarget.songs(["trio"]), .album("album-trio"), .artist(artist)] {
            await first.recordingOrder.toggle(target)
        }
        let trio = try #require(first.library.index.composer(named: "Louise Farrenc")?.works.first)
        let item = QueueItem(work: trio, recording: try #require(trio.recordings.first))
        let history = PlaybackHistory(server: client, defaults: .standard)
        history.save(items: [item], movement: 0, position: 12.5)
        history.begin(item: item, movement: 0, position: 0)
        history.hear(item: item, movement: 0, position: 400, duration: 600, enabled: true)
        await history.flush()
        #expect(history.trouble == nil)

        // The next launch has the queue and the favourites from the device.
        let model = phone.launch(sample: sample)
        await model.start()
        model.sweep.stop()
        #expect(model.playback.state.item?.id == item.id)
        #expect(model.playback.state.isPaused)
        #expect(abs(model.playback.state.position - 12.5) < 0.001)
        #expect(model.library.starredSongs == ["trio"])
        #expect(model.recordingOrder.isFavourite(album: "album-trio"))
        #expect(model.recordingOrder.isFavourite(person: "Louise Farrenc"))

        // Every way that sends listener data in the app.
        model.playback.seek(to: 30)
        await model.playback.saveQueue()
        await model.playback.synchronizeListeningData()
        await model.recordingOrder.refresh()
        await model.refreshDiagnostics()
        await model.checkForChanges()
        await model.pullToRefresh()
        await model.fullSync()
        model.sweep.stop()
        #expect(model.library.starredSongs == ["trio"])
        // Nothing went wrong, and nothing waits: the data belongs on the device.
        #expect(model.serverTrouble == nil)
        #expect(model.recordingOrder.refreshError == nil)
        #expect(!model.recordingOrder.pendingChanges.isEmpty)
        #expect(model.waitingFavourites.isEmpty)

        model.playback.stop()
        await model.playback.saveQueue()
        model.signOut()
        #expect(calls(sample).contains("search3"))
        #expect(calls(sample).isSubset(of: Self.reads))
    }

    /// The plays stay in the device storage of this account.
    @Test func thePlaysStayOnTheDevice() async throws {
        let sample = try makeLogin("sample", isSample: true)
        let client = SubsonicClient(credentials: sample)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let song = Song(id: "sonata", title: "Sonata", album: "Album", duration: 600)
        let recording = WorkIndex.Recording(id: "r", album: "Album", songs: [song])
        let work = WorkIndex.Work(id: "w", title: "W", composer: "C", isTagged: false, recordings: [recording])
        let item = QueueItem(work: work, recording: recording)
        let history = PlaybackHistory(server: client, defaults: defaults)
        history.begin(item: item, movement: 0, position: 0)
        history.hear(item: item, movement: 0, position: 400, duration: 600, enabled: true)
        await history.flush()
        #expect(calls(sample).isEmpty)

        // A server that takes plays finds the kept one under the same key.
        let reader = InMemoryServer(listeningDataKey: client.listeningDataKey)
        let next = PlaybackHistory(server: reader, defaults: defaults)
        next.retryScrobbles()
        await next.flush()
        #expect(await reader.scrobbles == ["sonata"])
    }

    // MARK: Another server

    @Test func theOwnServerGetsNothingAndTheVisitIsKept() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        let own = try makeLogin("own", isSample: false)
        let model = phone.launch(sample: sample)
        #expect(await model.trySampleServer() == nil)
        model.openLibrary()
        await model.recordingOrder.toggle(.songs(["trio"]))
        await model.recordingOrder.toggle(.album("album-trio"))

        #expect(await model.signIn(own) == nil)
        #expect(model.credentials == own)
        // The listener chooses the music of the own server, as after every first sign-in.
        #expect(model.onboarding == .filter)
        #expect(!model.recordingOrder.isFavourite(album: "album-trio"))
        await model.setFilter()
        await model.start()
        model.sweep.stop()
        #expect(calls(own).isDisjoint(with: ["star", "unstar", "scrobble", "savePlayQueue"]))
        #expect(calls(sample).isSubset(of: Self.reads))

        // The own server keeps its own stars, and the way back to the sample server finds the favourites.
        model.signOut()
        #expect(await model.trySampleServer() == nil)
        #expect(model.onboarding == nil)
        #expect(model.recordingOrder.isFavourite(album: "album-trio"))
    }

    @Test func backLeadsToWelcomeAndKeepsTheFavourites() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        let model = phone.launch(sample: sample)
        #expect(await model.trySampleServer() == nil)
        await model.recordingOrder.toggle(.album("album-trio"))
        model.leaveSampleServer()
        #expect(model.onboarding == .welcome)
        #expect(phone.launch(sample: sample).onboarding == .welcome)

        #expect(await model.trySampleServer() == nil)
        #expect(model.onboarding == .composer)
        #expect(model.recordingOrder.isFavourite(album: "album-trio"))
    }

    /// Only Back from the sample server signs out this way.
    @Test func leavingChangesNoOtherServer() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let own = try makeLogin("own", isSample: false)
        let model = phone.launch()
        #expect(await model.signIn(own) == nil)
        model.leaveSampleServer()
        #expect(model.credentials == own)
    }

    // MARK: The same account another way

    /// Anyone can read the login out of the app and type it on Connect.
    @Test func theTypedLoginIsTheSampleServerToo() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        let model = phone.launch(sample: sample)
        let typed = ServerCredentials(url: sample.url, username: sample.username.uppercased(), password: "x")
        #expect(await model.signIn(typed) == nil)
        #expect(model.credentials?.isSample == true)
        await model.recordingOrder.toggle(.songs(["trio"]))
        #expect(calls(sample).isSubset(of: Self.reads))
    }

    /// An update can hold another login of the sample server, or none.
    @Test func anUpdateStillKnowsTheAccount() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        #expect(await phone.launch(sample: sample).trySampleServer() == nil)
        let update = phone.launch()
        #expect(update.credentials?.isSample == true)
        await update.recordingOrder.toggle(.album("album-trio"))
        #expect(calls(sample).isSubset(of: Self.reads))

        update.signOut()
        let own = try makeLogin("own", isSample: false)
        #expect(await update.signIn(own) == nil)
        #expect(phone.launch().credentials?.isSample == false)
    }
}
