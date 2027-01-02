import Foundation
import Testing

@testable import Klassik

/// Onboarding as the app model gives it: the step, what is saved, and which requests leave the device.
@MainActor
struct OnboardingTests {
    /// One iPhone: its settings and files, and every request for a cover or a lookup that left it.
    @MainActor
    final class Phone {
        let root = FileManager.default.temporaryDirectory.appending(path: "onboarding-\(UUID().uuidString)")
        let suite = "OnboardingTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let store: CredentialStore
        let nowPlaying = RecordingNowPlaying()
        /// The cover IDs that the app asked the server for.
        private(set) var covers: [String] = []
        /// The hosts of the lookups: MusicBrainz and Wikidata.
        private(set) var lookups: [String] = []
        /// How MusicBrainz answers. It knows nothing.
        var worksStatus = 404
        /// How many requests about works went to MusicBrainz.
        var workLookups: Int { lookups.count(where: { $0 == MusicBrainz.base.host() }) }

        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            store = CredentialStore(defaults: defaults)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            URLProtocol.registerClass(MusicServer.self)
        }

        /// Starts the app. A second launch finds what the first one saved. `sample` is the login that the build holds.
        /// `peopleHold` holds each lookup of a person, and `worksHold` each answer about a work.
        func launch(
            sample: ServerCredentials? = nil, peopleHold: HeldSleep? = nil, worksHold: HeldSleep? = nil
        ) -> AppModel {
            let lookUp: Web.Fetch = { request in
                await self.note(request)
                return .init(data: Data(), status: 404)
            }
            let lookUpWork: Web.Fetch = { request in
                await self.note(request)
                await worksHold?.sleep(.seconds(1))
                return .init(data: Data(), status: await self.worksStatus)
            }
            let lookUpPerson: Web.Fetch = { request in
                await peopleHold?.sleep(.seconds(1))
                return try await lookUp(request)
            }
            let covers = AlbumCovers(
                store: ImageStore(folder: root.appending(path: "art")), folder: root.appending(path: "covers"),
                fetch: { try self.refuseCover($0) })
            return AppModel(
                store: store, library: Library(cacheURL: root.appending(path: "library.json"), defaults: defaults),
                listener: ListenerData(folder: root.appending(path: "listeners")), defaults: defaults,
                trackStore: tracks(), albumCovers: covers,
                enrichment: Enrichment(
                    musicBrainz: MusicBrainz(fetch: lookUpWork, pacer: Pacer(interval: 0)),
                    wikidata: Wikidata(fetch: lookUp, pacer: Pacer(interval: 0)),
                    cacheURL: root.appending(path: "enrichment.json")),
                people: PersonFactsStore(
                    service: PersonFactsService(fetch: lookUpPerson, pacer: WikimediaPacer(interval: .zero)),
                    cacheURL: root.appending(path: "people.json")),
                sampleServer: sample, nowPlaying: nowPlaying)
        }

        private func tracks() -> TrackStore {
            let root = root
            return TrackStore(
                cacheFolder: root.appending(path: "cache"), downloadFolder: root.appending(path: "downloads"),
                defaults: defaults,
                fetch: { _, _ in
                    let file = root.appending(path: UUID().uuidString)
                    try Data(count: 10).write(to: file)
                    return file
                })
        }

        private func note(_ request: URLRequest) {
            lookups.append(request.url?.host() ?? "")
        }

        /// The server has no image for any ID, so the pass goes on to the next cover.
        private func refuseCover(_ request: URLRequest) throws -> (Data, URLResponse) {
            let url = try #require(request.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            covers.append(items.first { $0.name == "id" }?.value ?? "")
            let answer = try #require(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil))
            return (Data(), answer)
        }

        func clear() {
            store.clear()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private static func song(_ id: String, genre: String, work: String? = nil, composer: String? = nil) -> Song {
        var song = LibraryTests.song(id, album: "album-\(id)", genre: genre, work: work, composer: composer)
        song.coverArt = "cover-\(id)"
        return song
    }

    /// One classical album and one that the default filter keeps out. MusicBrainz is asked only for a work with a
    /// catalogue number.
    private static let songs = [
        song("sonata", genre: "Classical", work: "Sonata No. 1, Op. 2 No. 1", composer: "Ludwig van Beethoven"),
        song("hit", genre: "Pop", work: "Hit", composer: "Joe"),
    ]

    /// A login on a server of its own, so that no test changes the server of another.
    private func makeLogin() throws -> ServerCredentials {
        let host = "onboarding-\(UUID().uuidString.lowercased()).test"
        MusicServer.set(host) { $0.songs = Self.songs }
        let url = try #require(URL(string: "https://\(host)"))
        return ServerCredentials(url: url, username: "joe-\(UUID().uuidString)", password: "x")
    }

    private func host(of login: ServerCredentials) -> String { login.url.host() ?? "" }

    @Test func tipsUseThePhonesSettings() throws {
        let phone = try Phone()
        defer { phone.clear() }
        phone.defaults.set(["rows"], forKey: Setting.shownTips.rawValue)
        let model = phone.launch()
        #expect(model.tips.tip(at: .libraryEdit) == nil)
        model.tips.showAgain()
        #expect(phone.defaults.stringArray(forKey: Setting.shownTips.rawValue) == nil)
        #expect(model.tips.tip(at: .libraryEdit) != nil)
    }

    /// A sign-out in an older build left the composers, but no list of accounts.
    @Test func welcomeOffersDeletionOfDataFromBeforeTheAccountList() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        var facts = PersonFactsStore.Cache()
        facts.composers["Ludwig van Beethoven"] = .person("Q255")
        try JSONFile.write(facts, to: phone.root.appending(path: "people.json"))
        #expect(!phone.store.hasStoredAccounts)
        let model = phone.launch()
        #expect(model.onboarding == .welcome)
        #expect(model.canDeleteDataFromWelcome)

        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        #expect(!model.canDeleteDataFromWelcome)
        model.signOut()
        #expect(model.canDeleteDataFromWelcome)

        let reset = DeviceDataReset(
            support: phone.root, caches: phone.root.appending(path: "caches"),
            temporary: phone.root.appending(path: "temporary"), documents: phone.root.appending(path: "documents"),
            defaults: phone.defaults, domain: phone.suite, deletePasswords: {},
            cookies: try #require(URLSessionConfiguration.ephemeral.httpCookieStorage),
            urlCache: URLCache(memoryCapacity: 0, diskCapacity: 0))
        try reset.begin()
        await model.retire()
        try await reset.finish()
        #expect(!phone.launch().canDeleteDataFromWelcome)
    }

    @Test func welcomeOffersDeletionWhenOnlyOldFilterSettingsRemain() throws {
        let phone = try Phone()
        defer { phone.clear() }
        let login = try makeLogin()
        phone.defaults.set(true, forKey: Setting.classicalFilterSet.key(of: login))

        #expect(!phone.store.hasStoredAccounts)
        let model = phone.launch()
        #expect(model.onboarding == .welcome)
        #expect(model.canDeleteDataFromWelcome)
    }

    @Test func aFreshInstallGoesFromWelcomeToTheApp() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        #expect(model.onboarding == .welcome)
        #expect(!model.canDeleteDataFromWelcome)

        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        #expect(model.onboarding == .filter)
        // The library is there when the Classical Filter page opens.
        #expect(model.library.songs.count == 2)
        #expect(model.library.totals.albums == 1)

        await model.setFilter()
        #expect(model.onboarding == .composer)
        #expect(LibraryPage.firstComposers(in: model.library.index).map(\.name) == ["Ludwig van Beethoven"])

        // A tap on a face opens the app on that page. A restart opens the Library.
        model.openLibrary(at: .composer("Ludwig van Beethoven"))
        #expect(model.onboarding == nil)
        #expect(model.firstPage == .composer("Ludwig van Beethoven"))
        let second = phone.launch()
        #expect(second.onboarding == nil)
        #expect(second.firstPage == nil)
    }

    // MARK: First composer

    @Test func goToLibrarySkipsTheFirstComposerForGood() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        await model.setFilter()
        model.openLibrary()
        #expect(model.onboarding == nil)
        #expect(model.firstPage == nil)
        #expect(phone.launch().onboarding == nil)
    }

    /// The page of the last listener must not open for the next one.
    @Test func aSignOutForgetsTheFirstPage() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        await model.setFilter()
        model.openLibrary(at: .composer("Ludwig van Beethoven"))
        model.signOut()
        #expect(model.firstPage == nil)
    }

    /// An edit just before Continue can leave albums without a composer. The step then does not show.
    @Test func withoutAComposerContinueOpensTheLibrary() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        MusicServer.set(host(of: login)) { $0.songs.append(Self.song("noise", genre: "Noise", work: "Noise")) }
        #expect(await model.signIn(login) == nil)
        model.library.filter = ClassicalFilter([[.genre("Noise")]])
        await model.setFilter()
        #expect(model.library.index.composers.isEmpty)
        #expect(model.onboarding == nil)
        #expect(phone.launch().onboarding == nil)
    }

    @Test(arguments: [true, false], [true, false]) func aRestartFollowsTheRefreshedComposers(
        hasCache: Bool, hasComposer: Bool
    ) async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        await model.setFilter()
        #expect(model.onboarding == .composer)
        if !hasCache { try FileManager.default.removeItem(at: phone.root.appending(path: "library.json")) }
        MusicServer.set(host(of: login)) {
            $0.songs = [
                Self.song("sonata", genre: "Classical", work: "Sonata No. 1", composer: hasComposer ? "Mozart" : nil)
            ]
            $0.lastModified = 2
        }

        let resumed = phone.launch()
        #expect(resumed.onboarding == .composer)
        await resumed.start()
        resumed.sweep.stop()
        #expect(resumed.library.totals.albums == 1)
        #expect(resumed.library.index.composers.map(\.name) == (hasComposer ? ["Mozart"] : []))
        #expect(resumed.onboarding == (hasComposer ? .composer : nil))
        #expect(phone.launch().onboarding == (hasComposer ? .composer : nil))
    }

    @Test func aRefreshKeepsTheComposerStepUntilTheLastComposerLeaves() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        await model.setFilter()
        MusicServer.set(host(of: login)) {
            $0.songs = [Self.song("sonata", genre: "Classical", work: "Sonata No. 1", composer: "Mozart")]
            $0.lastModified = 2
        }
        await model.checkForChanges()
        #expect(model.library.index.composers.map(\.name) == ["Mozart"])
        #expect(model.onboarding == .composer)

        MusicServer.set(host(of: login)) {
            $0.songs = [Self.song("sonata", genre: "Classical", work: "Sonata No. 1")]
            $0.lastModified = 3
        }
        await model.checkForChanges()
        #expect(model.library.index.composers.isEmpty)
        #expect(model.onboarding == nil)
    }

    /// Back edits the filter again, so the lookups end and a restart comes back to the Classical Filter.
    @Test func backToTheFilterAsksForContinueAgain() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        await model.setFilter()
        model.reopenFilter()
        #expect(model.onboarding == .filter)
        #expect(phone.launch().onboarding == .filter)
        await model.start()
        await model.albumCovers.idle()
        #expect(phone.covers.isEmpty)
        #expect(phone.lookups.isEmpty)

        await model.setFilter()
        #expect(model.onboarding == .composer)
        model.openLibrary()
        model.reopenFilter()
        #expect(model.onboarding == nil)
    }

    /// The works pass tries again by itself after a failure. Back ends that too, until the next Continue.
    @Test func backToTheFilterDropsTheWorksPass() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        await model.setFilter()
        phone.worksStatus = 500
        await model.start()
        await model.enrichment.idle()
        #expect(model.onboarding == .composer)
        #expect(model.enrichment.count?.total == 1)
        let waiting = try #require(model.enrichment.retry)
        let sent = phone.workLookups

        model.reopenFilter()
        #expect(model.enrichment.count == nil)
        #expect(model.enrichment.retry == nil)
        await waiting.value
        #expect(phone.workLookups == sent)

        await model.setFilter()
        await model.start()
        await model.enrichment.idle()
        #expect(phone.workLookups > sent)
        model.sweep.stop()
        model.enrichment.stop()
    }

    /// Back ends a works pass that runs, also when more works wait in it. The next Continue starts a new one.
    @Test func backDuringTheWorksPassSendsNothingMore() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let hold = HeldSleep()
        let model = phone.launch(worksHold: hold)
        let login = try makeLogin()
        let clara = Self.song("trio", genre: "Classical", work: "Piano Trio, Op. 17", composer: "Clara Schumann")
        MusicServer.set(host(of: login)) { $0.songs.append(clara) }
        #expect(await model.signIn(login) == nil)
        await model.setFilter()
        let start = Task { await model.start() }
        #expect(await hold.next() == 1)
        #expect(phone.workLookups == 1)

        model.reopenFilter()
        await start.value
        await model.enrichment.idle()
        #expect(phone.workLookups == 1)
        #expect(model.enrichment.count == nil)
        #expect(model.enrichment.lastError == nil)

        await model.setFilter()
        let next = Task { await model.start() }
        #expect(await hold.next() == 1)
        #expect(phone.workLookups == 2)
        model.sweep.stop()
        model.enrichment.stop()
        await next.value
    }

    /// The lookups run while the step shows. The queue of the server waits, because Onboarding shows no player.
    @Test func theQueueWaitsForTheEndOfOnboarding() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        MusicServer.set(host(of: login)) { $0.queue = ["sonata"] }
        #expect(await model.signIn(login) == nil)
        await model.setFilter()
        await model.start()
        #expect(model.onboarding == .composer)
        for _ in 0..<300 where phone.lookups.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!phone.lookups.isEmpty)
        #expect(model.playback.item == nil)

        model.openLibrary()
        await model.start()
        model.sweep.stop()
        #expect(model.playback.item?.recording.songs.map(\.id) == ["sonata"])
    }

    /// A listener who chose a composer plays a first recording next. Until then nothing plays, so that no timeline
    /// takes the turn of the tips on those pages. The queue stays on the server for the next launch.
    @Test func theQueueWaitsWhileTheFirstRecordingIsAhead() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        MusicServer.set(host(of: login)) { $0.queue = ["sonata"] }
        #expect(await model.signIn(login) == nil)
        await model.setFilter()
        model.openLibrary(at: .composer("Ludwig van Beethoven"))
        await model.start()
        model.sweep.stop()
        #expect(model.playback.item == nil)
        #expect(!model.showsTimeline)
        #expect(phone.nowPlaying.nowPlayingInfo == nil)
        // The app saves the queue when it goes to the background.
        await model.playback.saveQueue()
        #expect(!MusicServer.calls(host(of: login)).contains("savePlayQueue"))

        let next = phone.launch()
        await next.start()
        next.sweep.stop()
        #expect(next.playback.item?.recording.songs.map(\.id) == ["sonata"])
        #expect(next.playback.isPaused)
    }

    /// Every way that starts a lookup in the app or in the background waits for Continue (ADR 0059).
    @Test func coversAndLookupsWaitForContinue() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        await model.start()
        await model.sweepPeopleInBackground()
        await model.checkForChanges()
        model.keepAlbumArt()
        model.textLanguagesChanged()
        await model.albumCovers.idle()
        try await Task.sleep(for: .milliseconds(100))
        #expect(phone.covers.isEmpty)
        #expect(phone.lookups.isEmpty)

        await model.setFilter()
        await model.start()
        await model.albumCovers.idle()
        for _ in 0..<300 where phone.lookups.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        model.sweep.stop()
        #expect(Set(phone.covers) == ["cover-sonata"])
        #expect(!phone.lookups.isEmpty)
    }

    /// The lookup line has nothing to count before Continue. After it, each job counts what the filter lets through.
    @Test func theLookupLineCountsAfterContinue() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        model.lookups.appear = .zero
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        await model.checkForChanges()
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.sweep.counts.isEmpty)
        #expect(model.enrichment.count == nil)
        #expect(model.albumCovers.count == LookupCount(done: 0, total: 1))
        #expect(model.lookups.isUnfinished)

        await model.setFilter()
        await model.start()
        await model.albumCovers.idle()
        model.sweep.stop()
        #expect(model.sweep.counts[.composer]?.total == 1)
        #expect(model.enrichment.count?.total == 1)
        // The server answered that it has no image, so the cover needs no more work.
        #expect(model.albumCovers.count == LookupCount(done: 1, total: 1))
        let reading = try #require(model.lookupReading)
        #expect(reading.jobs.allSatisfy { $0.count != nil })
    }

    /// A return to the app or a reconnect can bring a changed library. Only after Continue does it start the lookups.
    @Test func aSyncLooksUpOnlyAfterContinue() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        let clara = Self.song("trio", genre: "Classical", work: "Piano Trio", composer: "Clara Schumann")
        MusicServer.set(host(of: login)) {
            $0.songs.append(clara)
            $0.lastModified = 2
        }
        // The first network path of the launch can run a check of its own, and then this one gives way.
        for _ in 0..<300 where model.library.songs.count < 3 {
            await model.checkForChanges()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.library.songs.count == 3)
        try await Task.sleep(for: .milliseconds(100))
        #expect(phone.covers.isEmpty)
        #expect(phone.lookups.isEmpty)
        #expect(model.sweep.counts.isEmpty)
        #expect(model.enrichment.count == nil)

        await model.setFilter()
        await model.start()
        #expect(model.enrichment.count?.total == 2)
        let fanny = Self.song("songs", genre: "Classical", work: "Six Songs", composer: "Fanny Hensel")
        MusicServer.set(host(of: login)) {
            $0.songs.append(fanny)
            $0.lastModified = 3
        }
        for _ in 0..<300 where model.enrichment.count?.total != 3 {
            await model.checkForChanges()
            try await Task.sleep(for: .milliseconds(10))
        }
        model.sweep.stop()
        #expect(model.library.songs.count == 4)
        #expect(model.enrichment.count?.total == 3)
        #expect(model.sweep.counts[.composer]?.total == 3)
        model.enrichment.stop()
    }

    /// A pull hands the persons that its sync adds to the pass that runs. They do not wait for its end.
    @Test func aPullJoinsTheRunningPeoplePass() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let hold = HeldSleep()
        let model = phone.launch(peopleHold: hold)
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        await model.setFilter()
        await model.start()
        // No lookup of a person gets an answer in this test, so the pass cannot end.
        #expect(model.sweep.isRunning)
        #expect(model.sweep.counts[.composer]?.total == 1)
        let clara = Self.song("trio", genre: "Classical", work: "Piano Trio", composer: "Clara Schumann")
        MusicServer.set(host(of: login)) { $0.songs.append(clara) }
        // The first network path of the launch can run a sync of its own, and then the pull gives way.
        for _ in 0..<300 where model.sweep.counts[.composer]?.total != 2 {
            await model.fullSync()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.sweep.isRunning)
        #expect(model.sweep.counts[.composer]?.total == 2)
        // Signed out, the pass that waits for the end of this one starts nothing.
        model.signOut()
        model.sweep.stop()
    }

    /// The index follows an edit later than the page. Nothing loads for the album that the edit keeps out.
    @Test func anEditJustBeforeContinueCounts() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        model.library.filter = ClassicalFilter([[.genre("Pop")]])
        await model.setFilter()
        await model.start()
        await model.albumCovers.idle()
        model.sweep.stop()
        #expect(Set(phone.covers) == ["cover-hit"])
    }

    @Test func aFilterWithoutAnAlbumIsNotSet() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        model.library.filter = ClassicalFilter([])
        await model.setFilter()
        #expect(model.onboarding == .filter)
    }

    @Test func aListenerWhoQuitsComesBackToTheSameStep() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        #expect(phone.launch().onboarding == .welcome)
        let login = try makeLogin()
        #expect(await phone.launch().signIn(login) == nil)

        let second = phone.launch()
        #expect(second.onboarding == .filter)
        await second.start()
        #expect(second.library.totals.albums == 1)
        await second.setFilter()
        let third = phone.launch()
        #expect(third.onboarding == .composer)
        await third.start()
        third.sweep.stop()
        #expect(third.onboarding == .composer)
        third.openLibrary()
        #expect(phone.launch().onboarding == nil)
    }

    /// Sign-out removes the library, so the same account takes the steps of a new installation again. The filter of the
    /// listener stays.
    @Test func aSignInAfterASignOutTakesEveryStep() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        let filter = ClassicalFilter([[.genre("Classical")]])
        model.library.filter = filter
        await model.setFilter()
        model.openLibrary()
        model.signOut()
        #expect(model.onboarding == .welcome)
        #expect(phone.launch().onboarding == .welcome)

        #expect(await model.signIn(login) == nil)
        #expect(model.onboarding == .filter)
        #expect(model.library.songs.count == 2)
        #expect(model.library.filter == filter)
        // A listener who quits here comes back to this step.
        #expect(phone.launch().onboarding == .filter)
        await model.setFilter()
        #expect(model.onboarding == .composer)
        model.openLibrary()
        #expect(phone.launch().onboarding == nil)
    }

    /// The same account with a new password, while its library is on the device.
    @Test func aSignInWithALibraryOpensTheLibrary() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        var login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        await model.setFilter()
        model.openLibrary()

        login.password = "new"
        #expect(await model.signIn(login) == nil)
        #expect(model.credentials == login)
        #expect(model.library.songs.count == 2)
        #expect(model.onboarding == nil)
    }

    // MARK: A Library without a track

    /// The system can remove the library file of a listener who is signed in. The Library then names the read, and a
    /// failure leaves its reason.
    @Test func anEmptyLibraryNamesTheReadAndItsFailure() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let login = try makeLogin()
        MusicServer.set(host(of: login)) {
            $0.delay = 0.3
            $0.refusesLibrary = true
        }
        try phone.store.save(login)
        phone.defaults.set(true, forKey: Setting.classicalFilterSet.key(of: login))
        let model = phone.launch()
        #expect(model.onboarding == nil)
        // Nothing shows before the app has looked for the file, so that a kept library opens without a flash.
        #expect(model.libraryState == .unknown)
        #expect(model.statusLine == nil)

        let start = Task { await model.start() }
        for _ in 0..<500 where model.libraryState == .unknown { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.libraryState == .reading)
        #expect(model.statusLine == .sync([L("Syncing… \(0) tracks")], isRunning: true, isSpoken: false))
        await start.value
        // The first network path of the launch can run a sync of its own.
        for _ in 0..<500 where model.libraryState != .missing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.libraryState == .missing)
        #expect(model.statusLine == nil)
        #expect(model.library.syncError != nil)

        MusicServer.set(host(of: login)) {
            $0.delay = 0
            $0.refusesLibrary = false
        }
        await model.readLibrary()
        model.sweep.stop()
        #expect(model.libraryState == .ready)
    }

    @Test func eachServerAndUserHasItsOwnFilterStep() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let joe = try makeLogin()
        #expect(await model.signIn(joe) == nil)
        await model.setFilter()
        let ann = ServerCredentials(url: joe.url, username: "ann-\(UUID().uuidString)", password: "x")
        MusicServer.set(host(of: joe)) { $0.songs = [Self.songs[0]] }
        #expect(await model.signIn(ann) == nil)
        #expect(model.onboarding == .filter)
        #expect(model.library.songs.count == 1)
        #expect(model.credentials == ann)
    }

    // MARK: Failures

    @Test func aRefusedLoginSaysSoAndSavesNothing() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        MusicServer.set(host(of: login)) { $0.refusesLogin = true }
        #expect(
            await model.signIn(login) == L("Sign-in failed: the server refused the username or password."))
        #expect(model.onboarding == .welcome)
        #expect(phone.store.load() == nil)
    }

    @Test func signInDistinguishesTimeoutFromOtherFailures() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        let hostname = host(of: login)

        MusicServer.set(hostname) { $0.transportError = .timedOut }
        #expect(await model.signIn(login) != nil)
        #expect(model.signInTimedOut)
        #expect(model.onboarding == .welcome)

        MusicServer.set(hostname) {
            $0.transportError = nil
            $0.refusesLogin = true
        }
        #expect(await model.signIn(login) != nil)
        #expect(!model.signInTimedOut)

        MusicServer.set(hostname) { $0.refusesLogin = false }
        #expect(await model.signIn(login) == nil)
        #expect(!model.signInTimedOut)
        #expect(model.onboarding == .filter)
    }

    @Test func aFailedLoginToAnotherAccountKeepsTheFirst() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let joe = try makeLogin()
        #expect(await model.signIn(joe) == nil)
        let ann = try makeLogin()
        MusicServer.set(host(of: ann)) { $0.isDown = true }
        #expect(await model.signIn(ann)?.isEmpty == false)
        #expect(model.credentials == joe)
        #expect(model.library.songs.count == 2)
    }

    @Test func aFailedSyncSaysSoAndCanRunAgain() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        MusicServer.set(host(of: login)) { $0.refusesLibrary = true }
        #expect(await model.signIn(login) == nil)
        #expect(model.onboarding == .filter)
        #expect(model.library.syncedAt == nil)
        #expect(model.library.syncError != nil)
        await model.setFilter()
        #expect(model.onboarding == .filter)

        MusicServer.set(host(of: login)) { $0.refusesLibrary = false }
        await model.readLibrary()
        #expect(model.library.syncError == nil)
        #expect(model.library.totals.albums == 1)
    }

    /// Onboarding has no Settings, so an old choice to stay offline must not hold up the first sync.
    @Test func signInEndsStayOffline() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        model.staysOffline = true
        let login = try makeLogin()
        #expect(await model.signIn(login) == nil)
        #expect(!model.staysOffline)
        #expect(model.library.songs.count == 2)
    }

    /// The answer of a sync that still runs belongs to the listener who left.
    @Test func aSyncOfASignedOutListenerChangesNothing() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let login = try makeLogin()
        MusicServer.set(host(of: login)) { $0.delay = 0.3 }
        let library = Library(cacheURL: phone.root.appending(path: "other.json"), defaults: phone.defaults)
        let sync = Task { await library.sync(with: SubsonicClient(credentials: login)) }
        for _ in 0..<300 where !library.isSyncing { try await Task.sleep(for: .milliseconds(1)) }
        #expect(library.isSyncing)
        library.clear()
        #expect(!library.isSyncing)
        await sync.value
        #expect(library.songs.isEmpty)
        #expect(library.syncedAt == nil)
        #expect(library.syncError == nil)
    }

    // MARK: An update of the app

    /// A server that has not scanned its files yet answers with no track. Try Again finds the music after the scan.
    @Test func aServerWithoutMusicCanBeReadAgain() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let model = phone.launch()
        let login = try makeLogin()
        #expect(!model.library.hasNoMusic)
        MusicServer.set(host(of: login)) { $0.songs = [] }
        #expect(await model.signIn(login) == nil)
        #expect(model.library.hasNoMusic)
        await model.setFilter()
        #expect(model.onboarding == .filter)

        MusicServer.set(host(of: login)) { $0.songs = Self.songs }
        await model.readLibrary()
        #expect(!model.library.hasNoMusic)
        #expect(model.library.totals.albums == 1)
    }

    @Test(arguments: [true, false])
    func reauthenticationBeforeTheCacheReadKeepsTheLibrary(completed: Bool) async throws {
        let phone = try Phone()
        defer { phone.clear() }
        var login = try makeLogin()
        try phone.store.save(login)
        if completed { phone.defaults.set(true, forKey: Setting.classicalFilterSet.key(of: login)) }
        try LibraryCache(server: login.url, username: login.username, syncedAt: .now, songs: Self.songs)
            .write(to: phone.root.appending(path: "library.json"))
        let model = phone.launch()
        #expect(model.onboarding == nil)
        login.password = "new"
        #expect(await model.signIn(login) == nil)
        #expect(model.onboarding == nil)
        await model.start()
        model.sweep.stop()
        #expect(model.isFilterSet)
        #expect(model.library.songs.count == 2)
    }

    @Test func aLoginWithoutACompletionKeyOrCacheNeedsOnboarding() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let login = try makeLogin()
        try phone.store.save(login)
        let model = phone.launch()
        #expect(model.needsOnboardingDecision)
        await model.readKeptLibrary()
        #expect(!model.needsOnboardingDecision)
        #expect(model.onboarding == .filter)
        #expect(phone.launch().onboarding == .filter)
    }

    @Test func aCacheReadFromBeforeClearChangesNothing() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let login = try makeLogin()
        let library = phone.launch().library
        let clear = Task { library.clear() }
        await library.load(for: login)
        await clear.value
        #expect(!library.hasLookedForCache)
        await library.sync(with: SubsonicClient(credentials: login))
        #expect(library.hasLookedForCache)
        library.clear()
        #expect(!library.hasLookedForCache)
    }

    @Test func anEmptyLibraryOffersRetryAfterAPull() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let login = try makeLogin()
        try phone.store.save(login)
        phone.defaults.set(true, forKey: Setting.classicalFilterSet.key(of: login))
        MusicServer.set(host(of: login)) { $0.refusesLibrary = true }
        let model = phone.launch()
        await model.start()
        await model.pullSync.pull(library: model.library, sync: { await model.fullSync() }, background: { false })
        #expect(model.showsLibraryReadStatus)
        #expect(model.library.syncError != nil)

        MusicServer.set(host(of: login)) {
            $0.refusesLibrary = false
            $0.songs = []
        }
        await model.pullSync.pull(library: model.library, sync: { await model.fullSync() }, background: { false })
        #expect(model.showsLibraryReadStatus)
        #expect(model.library.hasNoMusic)

        model.staysOffline = true
        #expect(!model.canRetryLibraryRead)
        // The pill has Go Online, and the page still says why it is empty.
        #expect(model.statusLine == .offline(.offline(.chosen)))
        #expect(model.showsLibraryReadStatus)
        await model.readLibrary()
        #expect(model.staysOffline)
    }

    @Test func skippingTheComposerOfflineRestoresTheQueueOnReconnect() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let login = try makeLogin()
        MusicServer.set(host(of: login)) { $0.queue = ["sonata"] }
        let first = phone.launch()
        #expect(await first.signIn(login) == nil)
        await first.setFilter()
        // A play that reached its threshold before the connection failed still has to reach the server.
        MusicServer.set(host(of: login)) { $0.isDown = true }
        let client = try #require(first.client)
        let history = PlaybackHistory(server: client, defaults: phone.defaults)
        let work = try #require(first.library.index.composers.first?.works.first)
        let recording = try #require(work.recordings.first)
        history.hear(
            item: QueueItem(work: work, recording: recording), movement: 0, position: 5, duration: 10,
            enabled: true)
        await history.flush()
        let model = phone.launch()
        await model.start()
        #expect(model.onboarding == .composer)
        model.openLibrary()
        await model.start()
        #expect(model.playback.item == nil)
        #expect(phone.nowPlaying.nowPlayingInfo == nil)
        let attempts = MusicServer.calls(host(of: login)).count(where: { $0 == "scrobble" })
        #expect(attempts > 0)
        MusicServer.set(host(of: login)) { $0.isDown = false }
        model.connection.networkChanged(to: .init())
        for _ in 0..<500 where model.playback.item == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.playback.item?.recording.songs.map(\.id) == ["sonata"])
        #expect(model.playback.isPaused)
        #expect(MusicServer.calls(host(of: login)).count(where: { $0 == "scrobble" }) > attempts)
        await model.playback.synchronizeListeningData()
        let savedAttempts = MusicServer.calls(host(of: login)).count(where: { $0 == "scrobble" })
        await model.playback.synchronizeListeningData()
        #expect(MusicServer.calls(host(of: login)).count(where: { $0 == "scrobble" }) == savedAttempts)
        model.sweep.stop()
    }

    /// An older installation opens the Library and restores its queue without showing Onboarding.
    @Test(arguments: [true, false]) func anUpdateKeepsTheQueue(completed: Bool) async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let login = try makeLogin()
        MusicServer.set(host(of: login)) { $0.queue = ["sonata"] }
        try phone.store.save(login)
        if completed { phone.defaults.set(true, forKey: Setting.classicalFilterSet.key(of: login)) }
        try LibraryCache(server: login.url, username: login.username, syncedAt: .now, songs: Self.songs)
            .write(to: phone.root.appending(path: "library.json"))

        let model = phone.launch()
        #expect(model.onboarding == nil)
        #expect(model.libraryState == .unknown)
        await model.start()
        #expect(model.onboarding == nil)
        #expect(model.isFilterSet)
        model.sweep.stop()
        #expect(model.playback.item?.recording.songs.map(\.id) == ["sonata"])
        #expect(model.playback.isPaused)
    }

    /// A signed-in listener keeps the library, downloads and listener data when the server does not answer.
    @Test func anUpdateKeepsTheLoginTheLibraryAndTheDownloads() async throws {
        let phone = try Phone()
        defer { phone.clear() }
        let login = try makeLogin()
        MusicServer.set(host(of: login)) { $0.isDown = true }
        try phone.store.save(login)
        try LibraryCache(server: login.url, username: login.username, syncedAt: .now, songs: Self.songs)
            .write(to: phone.root.appending(path: "library.json"))
        let recording = WorkIndex.Recording(
            id: "r1", album: "Album", songs: [Song(id: "a", title: "Track a", suffix: "mp3")])
        let old = phone.launch()
        old.tracks.download(recording, title: "Work", client: try #require(old.client))
        for _ in 0..<500 where old.tracks.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        try #require(old.tracks.isDownloaded(recording))
        let listener = ListenerData(folder: phone.root.appending(path: "listeners")).attach(login)
        var data = listener.data
        data.recentSearches = [RecentSearch(text: "Brahms", conditions: [])]
        let work = try #require(WorkIndex(songs: [Self.songs[0]]).composers.first?.works.first)
        let place = NotePlace(recording: try #require(work.recordings.first).id, movement: 0)
        data.favouriteWorks = [work.id]
        data.favouriteAlbums = ["album-sonata"]
        data.notes[place.recording] = [ListeningNote(movement: 0, at: 1, end: nil, text: "Oboe")]
        try listener.save(data)

        let model = phone.launch()
        #expect(model.onboarding == nil)
        #expect(model.credentials == login)
        await model.start()
        #expect(model.library.totals.albums == 1)
        #expect(model.onboarding == nil)
        #expect(model.isFilterSet)
        #expect(model.credentials == login)
        #expect(model.library.songs.count == 2)
        #expect(model.tracks.isDownloaded(recording))
        #expect(model.recentSearches.entries.map(\.text) == ["Brahms"])
        #expect(model.recordingOrder.favouriteWorks.map(\.id) == [work.id])
        #expect(model.recordingOrder.favouriteAlbums.count == 1)
        #expect(model.notes.notes(at: place).map(\.text) == ["Oboe"])
        model.sweep.stop()
    }
}

/// The servers of these tests, one for each host, behind the shared session.
final class MusicServer: URLProtocol {
    struct Script {
        var songs: [Song] = []
        /// Another date makes the app sync again.
        var lastModified = 1
        var refusesLogin = false
        var refusesLibrary = false
        var isDown = false
        var transportError: URLError.Code?
        /// The IDs of the songs in the saved queue.
        var queue: [String] = []
        /// Seconds before an answer.
        var delay = 0.0
        /// The endpoints that the app asked for.
        var calls: [String] = []
    }

    /// The loader and its client belong to one request, and only its answer uses them.
    private struct Loading: @unchecked Sendable {
        let loader: MusicServer
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var scripts: [String: Script] = [:]

    static func set(_ host: String, _ change: (inout Script) -> Void) {
        lock.withLock { change(&scripts[host, default: Script()]) }
    }

    static func calls(_ host: String) -> [String] {
        lock.withLock { scripts[host]?.calls ?? [] }
    }

    private static func script(_ request: URLRequest) -> Script? {
        lock.withLock { request.url?.host().flatMap { scripts[$0] } }
    }

    override class func canInit(with request: URLRequest) -> Bool { script(request) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let script = Self.script(request), let url = request.url else { return }
        Self.set(url.host() ?? "") { $0.calls.append(url.lastPathComponent) }
        let loading = Loading(loader: self)
        DispatchQueue.global().asyncAfter(deadline: .now() + script.delay) { loading.loader.answer(script) }
    }

    private func answer(_ script: Script) {
        if let code = script.transportError {
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        guard !script.isDown, let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body(of: url.lastPathComponent, script).utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of endpoint: String, _ script: Script) -> String {
        if script.refusesLogin {
            return failure(code: 40, "Wrong username or password")
        }
        if endpoint == "getIndexes" {
            return """
                {"subsonic-response":{"status":"ok","version":"1.16.1",
                "indexes":{"lastModified":\(script.lastModified)}}}
                """
        }
        if endpoint == "getPlayQueue", let current = script.queue.first {
            let entry = json(script.songs.filter { script.queue.contains($0.id) })
            return """
                {"subsonic-response":{"status":"ok","version":"1.16.1",
                "playQueue":{"current":"\(current)","entry":\(entry)}}}
                """
        }
        guard endpoint == "search3" else { return #"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"# }
        if script.refusesLibrary { return failure(code: 0, "The library is not ready") }
        return """
            {"subsonic-response":{"status":"ok","version":"1.16.1","searchResult3":{"song":\(json(script.songs))}}}
            """
    }

    /// The songs of a test always encode, so the empty list never shows.
    private static func json(_ songs: [Song]) -> String {
        (try? JSONEncoder().encode(songs)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    private static func failure(code: Int, _ message: String) -> String {
        """
        {"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":\(code),"message":"\(message)"}}}
        """
    }

    override func stopLoading() {}
}
