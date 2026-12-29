import Foundation
import Testing

@testable import Klassik

/// The sample server as the app model uses it: one tap in, no write out, and the listener data on the iPhone.
@MainActor
struct SampleServerTests {
    private typealias Phone = OnboardingTests.Phone

    /// Every call that may reach the sample server.
    private static let reads: Set = [
        "ping", "getOpenSubsonicExtensions", "getIndexes", "getScanStatus", "search3",
    ]

    /// A login on a server of its own, with a user of its own in the Keychain. Other listeners left a star, plays and a
    /// queue there.
    private func makeLogin(_ name: String, isSample: Bool) throws -> ServerCredentials {
        URLProtocol.registerClass(MusicServer.self)
        let host = "\(name)-\(UUID().uuidString.lowercased()).test"
        // MusicBrainz is asked only for a work with a catalogue number.
        var song = LibraryTests.song(
            "sonata", album: "album-sonata", genre: "Classical", work: "Sonata No. 1, Op. 2 No. 1",
            composer: "Ludwig van Beethoven")
        song.duration = 600
        song.starred = "2026-01-01T00:00:00Z"
        song.playCount = 7
        song.played = "2026-01-01T00:00:00Z"
        var second = LibraryTests.song(
            "trio", album: "album-trio", genre: "Classical", work: "Trio No. 1, Op. 33", composer: "Louise Farrenc")
        second.duration = 600
        MusicServer.set(host) {
            $0.songs = [song, second]
            $0.queue = ["sonata"]
        }
        let url = try #require(URL(string: "https://\(host)"))
        return ServerCredentials(url: url, username: "listener-\(UUID().uuidString)", password: "x", isSample: isSample)
    }

    /// The server changes: its one album names no composer.
    private func dropComposers(_ login: ServerCredentials) throws {
        let host = try #require(login.url.host())
        MusicServer.set(host) {
            $0.songs = [LibraryTests.song("sonata", genre: "Classical", work: "Sonata No. 1")]
            $0.lastModified = 2
        }
    }

    private func calls(_ login: ServerCredentials) -> Set<String> {
        Set(MusicServer.calls(login.url.host() ?? ""))
    }

    /// Listens to the trio past the half, as the playback session records it: one queue and one play.
    private func listen(_ model: AppModel, _ client: SubsonicClient) async throws -> QueueItem {
        let trio = try #require(model.library.index.composer(named: "Louise Farrenc")?.works.first)
        let item = QueueItem(work: trio, recording: try #require(trio.recordings.first))
        let history = PlaybackHistory(server: client, defaults: .standard)
        history.save(items: [item], movement: 0, position: 12.5)
        history.begin(item: item, movement: 0, position: 0)
        history.hear(item: item, movement: 0, position: 400, duration: 600, enabled: true)
        await history.flush()
        #expect(history.trouble == nil)
        return item
    }

    /// What Connect makes of the typed text.
    private func typed(_ address: String, _ login: ServerCredentials) throws -> ServerCredentials {
        var entry = LoginEntry(login: nil)
        entry.address = address
        entry.username = login.username
        entry.password = login.password
        return try #require(entry.credentials)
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

    /// With nothing to pick, the Library opens at once, also when Connect has read the library before.
    @Test(arguments: [true, false]) func withoutAComposerTheLibraryOpens(connectsFirst: Bool) async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        try dropComposers(sample)
        let model = phone.launch(sample: sample)
        if connectsFirst {
            #expect(await model.signIn(sample) == nil)
            #expect(model.onboarding == .filter)
        }
        #expect(await model.trySampleServer() == nil)
        #expect(model.library.totals.albums == 1)
        #expect(model.credentials == sample)
        #expect(model.onboarding == nil)
        #expect(phone.launch(sample: sample).onboarding == nil)
    }

    /// The step ends while its page still shows, so a late Back must not sign out.
    @Test func backAfterTheLastComposerLeftKeepsTheListenerInTheApp() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        let model = phone.launch(sample: sample)
        #expect(await model.trySampleServer() == nil)
        #expect(model.onboarding == .composer)
        try dropComposers(sample)
        await model.checkForChanges()
        #expect(model.library.index.composers.isEmpty)
        #expect(model.onboarding == nil)

        model.leaveSampleServer()
        #expect(model.credentials == sample)
        #expect(model.onboarding == nil)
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
        #expect(first.playback.item == nil)

        let artist = Song.Artist(id: "c", name: "Louise Farrenc")
        for target in [FavouriteTarget.songs(["trio"]), .album("album-trio"), .artist(artist)] {
            await first.recordingOrder.toggle(target)
        }
        let item = try await listen(first, client)

        // The next launch has the queue and the favourites from the device.
        let model = phone.launch(sample: sample)
        await model.start()
        model.sweep.stop()
        #expect(model.playback.item?.id == item.id)
        #expect(model.playback.isPaused)
        #expect(abs(model.playback.position - 12.5) < 0.001)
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

    /// The works of the sample server are no longer asked for on Welcome.
    @Test func backDuringTheWorksPassSendsNothingMore() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        let hold = HeldSleep()
        let model = phone.launch(sample: sample, worksHold: hold)
        #expect(await model.trySampleServer() == nil)
        let start = Task { await model.start() }
        #expect(await hold.next() == 1)
        #expect(phone.workLookups == 1)

        model.leaveSampleServer()
        await start.value
        await model.enrichment.idle()
        #expect(model.onboarding == .welcome)
        #expect(phone.workLookups == 1)
        #expect(model.enrichment.count == nil)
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

    /// The account stays read only after a sign-out, also in a build that no longer holds its login. The plays that
    /// wait on the iPhone must not go out either.
    @Test func theAccountStaysReadOnlyAfterAnUpdateAndANewSignIn() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        let client = SubsonicClient(credentials: sample)
        defer { forget(client) }
        let first = phone.launch(sample: sample)
        #expect(await first.trySampleServer() == nil)
        _ = try await listen(first, client)

        let update = phone.launch()
        let login = try typed(sample.url.absoluteString, sample)
        // Connect Your Own Server with the login of this account, then the same after a sign-out.
        for _ in 0..<2 {
            #expect(await update.signIn(login) == nil)
            #expect(update.credentials?.isSample == true)
            await update.recordingOrder.toggle(.album("album-trio"))
            await update.playback.synchronizeListeningData()
            #expect(phone.launch().credentials?.isSample == true)
            update.signOut()
        }
        #expect(calls(sample).isSubset(of: Self.reads))
    }

    /// An address with the default port, or without it, reaches the same server.
    @Test(arguments: [true, false])
    func theDefaultPortNamesTheSampleServerToo(isInBuild: Bool) async throws {
        let phone = try Phone()
        defer { phone.clear() }
        var sample = try makeLogin("sample", isSample: true)
        let short = sample.url.absoluteString
        if isInBuild { sample.url = try #require(URL(string: short + ":443")) }
        let model = phone.launch(sample: sample)
        let login = try typed(isInBuild ? short : short + ":443/", sample)
        #expect(await model.signIn(login) == nil)
        #expect(model.credentials?.isSample == true)
        await model.recordingOrder.toggle(.album("album-trio"))
        #expect(calls(sample).isSubset(of: Self.reads))

        // The button opens the account that the listener typed, with its favourites.
        model.signOut()
        #expect(await model.trySampleServer() == nil)
        #expect(model.recordingOrder.isFavourite(album: "album-trio"))
    }

    @Test(arguments: [
        "https://Music.Example.org", "HTTPS://music.example.org", "https://music.example.org:443",
        "https://music.example.org/", "https://MUSIC.example.org:443//",
    ])
    func equalAddressesAreOneAccount(address: String) throws {
        let phone = try Phone()
        defer { phone.clear() }
        let url = try #require(URL(string: "https://music.example.org"))
        let first = ServerCredentials(url: url, username: "joe", password: "x")
        phone.store.remember(first)
        let again = ServerCredentials(url: try #require(URL(string: address)), username: "joe", password: "x")
        // The first address stays, because the data of the account hangs on it.
        #expect(phone.store.recognized(again, sample: nil) == first)
    }

    @Test(arguments: [
        ("https://music.example.org:8443", "joe"), ("http://music.example.org", "joe"),
        ("https://music.example.org/navidrome", "joe"), ("https://example.org", "joe"),
        ("https://music.example.org", "Joe"),
    ])
    func anotherAddressOrUserIsAnotherAccount(address: String, username: String) throws {
        let phone = try Phone()
        defer { phone.clear() }
        let url = try #require(URL(string: "https://music.example.org"))
        phone.store.remember(ServerCredentials(url: url, username: "joe", password: "x"))
        let other = ServerCredentials(url: try #require(URL(string: address)), username: username, password: "x")
        #expect(phone.store.recognized(other, sample: nil) == other)
    }

    /// A redirect or a second port can lead to the shared account, so every address on its host counts.
    @Test(arguments: ["http://sample.example.org", "https://sample.example.org:8443", "https://sample.example.org/x"])
    func everyAddressOnTheSampleHostIsReadOnly(address: String) throws {
        let phone = try Phone()
        defer { phone.clear() }
        let url = try #require(URL(string: "https://sample.example.org"))
        let sample = ServerCredentials(url: url, username: "listener", password: "x", isSample: true)
        let login = ServerCredentials(url: try #require(URL(string: address)), username: "listener", password: "x")
        #expect(phone.store.recognized(login, sample: sample).isSample)
        #expect(!phone.store.recognized(login, sample: nil).isSample)
        phone.store.remember(sample)
        #expect(phone.store.recognized(login, sample: nil).isSample)
    }

    // MARK: Stay Offline

    /// The queue is on the iPhone, so it needs no server.
    @Test func theQueueComesBackInStayOffline() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let sample = try makeLogin("sample", isSample: true)
        let client = SubsonicClient(credentials: sample)
        defer { forget(client) }
        let first = phone.launch(sample: sample)
        #expect(await first.trySampleServer() == nil)
        first.openLibrary()
        let item = try await listen(first, client)
        first.staysOffline = true

        let model = phone.launch(sample: sample)
        #expect(model.staysOffline)
        await model.start()
        #expect(model.playback.item?.id == item.id)
        #expect(model.playback.isPaused)
        #expect(abs(model.playback.position - 12.5) < 0.001)
    }

    /// Sign-out removed the library, so the next sign-in must read it, whatever the old choice was.
    @Test(arguments: [true, false])
    func aNewSignInEndsStayOffline(isSample: Bool) async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let login = try makeLogin("server", isSample: isSample)
        let model = phone.launch(sample: isSample ? login : nil)
        func enter() async -> String? {
            if isSample { return await model.trySampleServer() }
            return await model.signIn(login)
        }
        #expect(await enter() == nil)
        await model.setFilter()
        model.openLibrary()
        model.staysOffline = true
        model.signOut()

        #expect(await enter() == nil)
        // The app starts by itself here: the filter of this account is set.
        #expect(model.onboarding == nil)
        #expect(!model.staysOffline)
        await model.start()
        for _ in 0..<500 where model.library.songs.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        model.sweep.stop()
        #expect(model.library.songs.count == 2)
    }
}
