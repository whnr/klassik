import Foundation
import Observation
import Synchronization
import Testing

@testable import Klassik

/// The state that the lookup line gets: which job it names, why a job waits, and when the first pass is done.
@MainActor
struct LookupProgressTests {
    private func job(_ kind: LookupJob.Kind, _ done: Int, _ total: Int, _ state: LookupJob.State = .running)
        -> LookupJob
    {
        LookupJob(kind: kind, count: LookupCount(done: done, total: total), state: state)
    }

    /// The jobs, all done but the given ones.
    private func reading(_ open: LookupJob...) -> LookupReading {
        LookupReading(
            jobs: LookupJob.Kind.allCases.map { kind in
                open.first { $0.kind == kind } ?? job(kind, 5, 5, .idle)
            })
    }

    private func makeDefaults() throws -> UserDefaults { try #require(UserDefaults(suiteName: UUID().uuidString)) }

    private func settle(_ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(5)) }
    }

    // MARK: The job of the line

    @Test func theFirstRunningJobHasTheLine() {
        let all = reading(
            job(.composers, 34, 112), job(.performers, 0, 428), job(.works, 210, 1384), job(.covers, 96, 391))
        #expect(all.current?.kind == .composers)
        #expect(reading(job(.performers, 57, 428), job(.covers, 1, 2)).current?.kind == .performers)
        #expect(reading(job(.works, 1_130, 1_384)).current?.kind == .works)
        #expect(reading(job(.covers, 380, 391)).current?.kind == .covers)
    }

    @Test func worksGoOnWhilePeopleWaitForAConnection() {
        let paused = reading(
            job(.composers, 34, 112, .waiting(.metered)), job(.performers, 0, 428, .waiting(.metered)),
            job(.works, 210, 1384))
        #expect(paused.current?.kind == .works)
        #expect(paused.jobs[0].trail == "Waiting, 34 of 112")
        #expect(paused.waits == [.metered])
    }

    @Test(
        arguments: [
            (.composers, .metered, "Waiting for Wi-Fi."),
            (.performers, .metered, "Waiting for Wi-Fi."),
            (.composers, .wikidata, "Waiting for Wikidata."),
            (.performers, .wikidata, "Waiting for Wikidata."),
            (.works, .musicBrainz, "Waiting for MusicBrainz."),
            (.workDates, .workDates, "Waiting for Wikidata."),
            (.covers, .lowData, "Paused in Low Data Mode."),
            (.covers, .server, "Waiting for your server."),
        ] as [(LookupJob.Kind, LookupJob.Wait, String)])
    func aWaitingJobNamesItsSource(kind: LookupJob.Kind, wait: LookupJob.Wait, line: String) throws {
        let current = try #require(reading(job(kind, 34, 112, .waiting(wait))).current)
        let content = StatusLineContent.lookup(current)
        #expect(content.mark == .pause)
        #expect(content.detailMessage == line)
        #expect(!wait.reason.isEmpty)
    }

    @Test func onlyPeopleLeftOnAMeteredConnection() {
        let waiting = reading(
            job(.composers, 34, 112, .waiting(.metered)), job(.performers, 0, 428, .waiting(.metered)))
        #expect(waiting.current?.state == .waiting(.metered))
    }

    @Test func aJobThatHasNotCountedOrStartedGivesNoLineAndIsNotDone() {
        let unknown = LookupReading(
            jobs: LookupJob.Kind.allCases.map { LookupJob(kind: $0, count: nil, state: .idle) })
        #expect(unknown.current == nil)
        #expect(!unknown.isDone)
        #expect(unknown.jobs[0].trail == "Waiting")
        #expect(reading(job(.works, 3, 9, .idle)).current == nil)
        #expect(reading().isDone)
        #expect(reading().jobs[0].trail == "Done")
    }

    // MARK: The states of the passes

    @Test func thePeoplePassSaysWhyItWaits() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func state(_ state: PersonSweep.State, isRunning: Bool = true, suits: Bool = true) -> LookupJob.State {
            LookupJob.State.people(state, isRunning: isRunning, suitsLongRuns: suits, now: now)
        }
        #expect(state(.running(done: 1, total: 2)) == .running)
        #expect(state(.idle, isRunning: false) == .idle)
        #expect(state(.paused(.connection), suits: false) == .waiting(.metered))
        // The pass sees a better connection only at its next look. Until then the line does not blame the old one.
        #expect(state(.paused(.connection)) == .running)
        #expect(state(.paused(.slowDown(until: now.addingTimeInterval(60)))) == .waiting(.wikidata))
        // A pause of a few seconds is part of the normal pace, so the line does not change for it.
        #expect(state(.paused(.slowDown(until: now.addingTimeInterval(5)))) == .running)
    }

    @Test func theWorksAndCoversSayWhyTheyWait() {
        #expect(LookupJob.State.works(isRunning: true, hasFailed: true) == .running)
        #expect(LookupJob.State.works(isRunning: false, hasFailed: true) == .waiting(.musicBrainz))
        #expect(LookupJob.State.works(isRunning: false, hasFailed: false) == .idle)
        #expect(
            LookupJob.State.works(isRunning: false, hasFailed: true, waitsFor: .workDates) == .waiting(.workDates))
        #expect(
            LookupJob.State.covers(isRunning: true, isConstrained: true, isUnanswered: false) == .waiting(.lowData))
        #expect(
            LookupJob.State.covers(isRunning: false, isConstrained: false, isUnanswered: true) == .waiting(.server))
        #expect(LookupJob.State.covers(isRunning: true, isConstrained: false, isUnanswered: false) == .running)
        #expect(LookupJob.State.covers(isRunning: false, isConstrained: false, isUnanswered: false) == .idle)
    }

    // MARK: The first pass

    @Test func theLineFollowsTheCountsAndGoesWhenTheFirstPassIsDone() async throws {
        let defaults = try makeDefaults()
        let passes = Passes(reading(job(.composers, 1, 3)))
        let progress = LookupProgress(defaults: defaults)
        progress.settle = .milliseconds(10)
        progress.appear = .milliseconds(10)
        progress.attach("a") { passes.reading }
        #expect(progress.isUnfinished)
        try await settle { progress.job != nil }
        #expect(progress.job?.count == LookupCount(done: 1, total: 3))

        passes.reading = reading(job(.composers, 2, 3))
        try await settle { progress.job?.count?.done == 2 }
        #expect(progress.job?.count?.done == 2)

        passes.reading = reading()
        try await settle { !progress.isUnfinished }
        #expect(progress.job == nil)
        #expect(!progress.isUnfinished)

        // A later pass, such as the one after a sync, runs without the line. A restart remembers that.
        passes.reading = reading(job(.works, 5, 6))
        try await Task.sleep(for: .milliseconds(50))
        #expect(progress.job == nil)
        let restarted = LookupProgress(defaults: defaults)
        restarted.appear = .zero
        restarted.attach("a") { passes.reading }
        try await Task.sleep(for: .milliseconds(50))
        #expect(restarted.job == nil)
        #expect(!restarted.isUnfinished)
    }

    @Test func aShortFirstPassShowsNoLine() async throws {
        let passes = Passes(reading(job(.covers, 1, 2)))
        let progress = LookupProgress(defaults: try makeDefaults())
        progress.settle = .zero
        progress.appear = .seconds(30)
        progress.attach("a") { passes.reading }
        passes.reading = reading(job(.composers, 5, 6))
        try await Task.sleep(for: .milliseconds(50))
        #expect(progress.job == nil)
        #expect(
            StatusLineContent.of(sync: .idle, step: nil, received: 0, lookup: progress.job, offline: .online) == nil)
        passes.reading = reading()
        try await settle { !progress.isUnfinished }
        #expect(progress.job == nil)
    }

    @Test func aNewCandidateNeedsItsOwnFullWait() async throws {
        let clock = StatusClock()
        let passes = Passes(reading(job(.composers, 1, 3, .waiting(.wikidata))))
        let progress = LookupProgress(defaults: try makeDefaults(), sleep: clock.sleep(for:))
        defer {
            progress.attach(nil) { nil }
            clock.finish()
        }
        progress.attach("a") { passes.reading }
        await clock.waitForSleep(1)
        await clock.advance(by: .seconds(9))
        passes.reading = reading(job(.works, 1, 3))
        await clock.waitForSleep(2)
        await clock.advance(by: .seconds(1))
        #expect(progress.job == nil)
        await clock.advance(by: .seconds(9))
        #expect(progress.job?.kind == .works)
        passes.reading = reading(job(.works, 2, 3, .waiting(.musicBrainz)))
        await clock.waitForSleep(3)
        await clock.advance(by: .seconds(9))
        #expect(progress.job?.state == .running)
        await clock.advance(by: .seconds(1))
        #expect(progress.job?.state == .waiting(.musicBrainz))
    }

    @Test func runningJobsShareOneVisibleWaitAndPullShowsTheLiveCandidate() async throws {
        let clock = StatusClock()
        let passes = Passes(reading(job(.composers, 1, 3)))
        let progress = LookupProgress(defaults: try makeDefaults(), sleep: clock.sleep(for:))
        defer {
            progress.attach(nil) { nil }
            clock.finish()
        }
        progress.attach("a") { passes.reading }
        await clock.waitForSleep(1)
        await clock.advance(by: .seconds(9))
        passes.reading = reading(job(.works, 1, 3))
        await clock.advance(by: .seconds(1))
        #expect(progress.job?.kind == .works)

        passes.reading = reading(job(.covers, 1, 3, .waiting(.server)))
        await clock.waitForSleep(2)
        progress.showCurrent()
        #expect(progress.job?.state == .waiting(.server))
        await clock.advance(by: .seconds(10))
        #expect(progress.job?.state == .waiting(.server))
    }

    @Test func aLookupCandidateDoesNotAgeInTheBackground() async throws {
        let clock = StatusClock()
        let passes = Passes(reading(job(.works, 1, 3, .waiting(.musicBrainz))))
        let progress = LookupProgress(defaults: try makeDefaults(), sleep: clock.sleep(for:))
        defer {
            progress.attach(nil) { nil }
            clock.finish()
        }
        progress.attach("a") { passes.reading }
        await clock.waitForSleep(1)
        await clock.advance(by: .seconds(9))
        progress.enterBackground()
        await clock.advance(by: .seconds(3600))
        #expect(progress.job == nil)
        progress.enterForeground()
        await clock.waitForSleep(2)
        passes.reading = reading(job(.works, 1, 3))
        await clock.waitForSleep(3)
        await clock.advance(by: .seconds(9))
        #expect(progress.job == nil)
        await clock.advance(by: .seconds(1))
        #expect(progress.job?.state == .running)
    }

    @Test func aShortPauseDoesNotChangeTheLine() async throws {
        let passes = Passes(reading(job(.composers, 1, 3)))
        let progress = LookupProgress(defaults: try makeDefaults())
        progress.settle = .milliseconds(10)
        progress.appear = .milliseconds(10)
        progress.attach("a") { passes.reading }
        try await settle { progress.job != nil }
        progress.settle = .seconds(30)
        passes.reading = reading(job(.composers, 1, 3, .waiting(.wikidata)))
        try await Task.sleep(for: .milliseconds(50))
        #expect(progress.job?.state == .running)
        passes.reading = reading(job(.composers, 2, 3))
        try await settle { progress.job?.count?.done == 2 }
        #expect(progress.job == job(.composers, 2, 3))
    }

    @Test func anotherAccountStartsItsOwnFirstPass() async throws {
        let progress = LookupProgress(defaults: try makeDefaults())
        progress.attach("a") { self.reading() }
        #expect(!progress.isUnfinished)
        progress.attach("b") { nil }
        #expect(progress.isUnfinished)
        // Signing out forgets the first pass: the covers of the account leave the device with it.
        progress.attach("a") { self.reading() }
        progress.attach(nil) { nil }
        #expect(!progress.isUnfinished)
        progress.attach("a") { nil }
        #expect(progress.isUnfinished)
    }

    // MARK: One line at a time

    @Test func theSyncGoesFirstThenTheLookup() {
        let lookup = job(.composers, 34, 112)
        func line(_ phase: PullSync.Phase, _ job: LookupJob?, offline: OfflineState = .online) -> StatusLineContent? {
            StatusLineContent.of(sync: phase, step: .reading, received: 500, lookup: job, offline: offline)
        }
        #expect(line(.idle, nil) == nil)
        #expect(line(.idle, lookup) == .lookup(lookup))
        #expect(line(.syncing, lookup) == .sync(["Syncing… 500 tracks"], isRunning: true, isSpoken: false))
        #expect(line(.done(background: true), lookup) == .result(failed: false))
        #expect(line(.done(background: true), nil) == .result(failed: false))
        #expect(line(.done(background: false), nil) == .result(failed: false))
        #expect(line(.failed("No answer."), lookup) == .result(failed: true))
        #expect(line(.failed("No answer."), lookup, offline: .offline(.chosen)) == .offline(.offline(.chosen)))
        #expect(line(.idle, lookup, offline: .offline(.chosen)) == .offline(.offline(.chosen)))
        #expect(line(.syncing, lookup, offline: .offline(.noNetwork)) == .offline(.offline(.noNetwork)))
    }

    @Test func theMarkAndWordsFollowTheJob() {
        let running = job(.works, 1, 2)
        let waiting = job(.workDates, 1, 2, .waiting(.workDates))
        #expect(StatusLineContent.lookup(running).mark == .spinner)
        #expect(StatusLineContent.lookup(job(.workDates, 1, 2, .idle)).mark == nil)
        #expect(StatusLineContent.lookup(running).detailMessage == "Adding dates and pictures…")
        #expect(StatusLineContent.result(failed: false).mark == nil)
        #expect(StatusLineContent.result(failed: true).mark == nil)
        #expect(StatusLineContent.result(failed: false).detailMessage == "Synced just now.")
        #expect(StatusLineContent.result(failed: true).detailMessage == "Sync failed.")
        #expect(StatusLineContent.result(failed: false).opensDetail)
        #expect(StatusLineContent.result(failed: true).opensDetail)
        #expect(StatusLineContent.lookup(waiting).detailMessage == "Waiting for Wikidata.")
    }

    @Test func theReserveIncludesTheSyncStatesEvenAfterTheFirstPass() {
        let reserve = StatusLineContent.reserve
        let count = PullSync.lines(.syncing, step: .reading, received: 0)
        #expect(reserve.contains(count[0]))
        #expect(reserve.contains("Synced just now. Details"))
        #expect(reserve.contains("Saving library…"))
        #expect(reserve.contains("Waiting for Wikidata. Details"))
        #expect(reserve.contains("Offline. Go Online"))
    }

    @Test func theSourceThatNeedsAnExplanationComesFirst() {
        let running = job(.works, 1, 2, .running)
        let works = job(.works, 1, 2, .waiting(.musicBrainz))
        let covers = job(.covers, 1, 2, .waiting(.lowData))
        let synced = StatusLineContent.result(failed: false)
        #expect(StatusLineContent.lookup(running).sources(lookup: running) == [.wikidata, .musicBrainz, .server])
        #expect(StatusLineContent.lookup(works).sources(lookup: works) == [.musicBrainz, .wikidata, .server])
        #expect(StatusLineContent.lookup(covers).sources(lookup: covers) == [.server, .wikidata, .musicBrainz])
        #expect(StatusLineContent.result(failed: true).sources(lookup: works) == [.server, .wikidata, .musicBrainz])
        #expect(synced.sources(lookup: nil) == [.wikidata, .musicBrainz, .server])
        #expect(synced.sources(lookup: works) == [.musicBrainz, .wikidata, .server])
    }

    @Test func theProgressRowsNameWhatWasChecked() {
        #expect(job(.composers, 1, 2).title == "Composers")
        #expect(job(.performers, 1, 2).title == "Performers")
        #expect(job(.works, 1, 2).title == "Works")
        #expect(job(.workDates, 1, 2).title == "Work dates")
        #expect(job(.covers, 1, 2).title == "Album covers")
    }

    // MARK: The counts of the passes

    @Test func theWorksCountWhatTheCacheAlreadyHolds() async {
        let stub = MusicBrainzStub()
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
        #expect(enrichment.count == nil)
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.count == LookupCount(done: 5, total: 5))
        enrichment.stop()
        #expect(enrichment.count == nil)
        // The second pass finds every work in the cache, so it starts at the end.
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.count == LookupCount(done: 5, total: 5))
        await enrichment.enrich(WorkIndex())
        #expect(enrichment.count == nil)
    }

    @Test func worksThatWaitForMusicBrainzStayOpen() async {
        let stub = MusicBrainzStub()
        for _ in 0..<2 { stub.fail("work/\(MusicBrainzStub.summerFirstMovement)", status: 500) }
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.lastError != nil)
        #expect((enrichment.count?.done ?? 5) < 5)
        #expect(enrichment.count?.total == 5)
    }

    @Test func thePeoplePassCountsEachKind() async throws {
        let bach = Person.composer("Johann Sebastian Bach")
        let nobody = Person.performer("Nobody Known")
        let stub = PersonStub(PersonStub.bachRules)
        stub.fail(["Nobody"])
        let store = PersonFactsStore(
            service: stub.service,
            cacheURL: FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json"))
        let sweep = PersonSweep(store: store, sleep: { _ in })
        #expect(sweep.counts.isEmpty)
        sweep.start([bach, nobody])
        #expect(sweep.counts[.composer] == LookupCount(done: 0, total: 1))
        #expect(sweep.counts[.performer] == LookupCount(done: 0, total: 1))
        await sweep.finish()
        // A performer whom the pass tried and postponed is no part of the first pass any more.
        #expect(sweep.counts[.composer] == LookupCount(done: 1, total: 1))
        #expect(sweep.counts[.performer] == LookupCount(done: 1, total: 1))
        sweep.start([bach, nobody])
        #expect(sweep.counts[.composer] == LookupCount(done: 1, total: 1))
        await sweep.finish()
        // A plan without people has nothing left to do. Only a missing plan is open.
        sweep.start([])
        let nothing = LookupCount(done: 0, total: 0)
        #expect(sweep.counts == [.composer: nothing, .performer: nothing])
        await sweep.finish()
        sweep.forgetCounts()
        #expect(sweep.counts.isEmpty)
    }

    private func bachSweep(
        connection: @escaping @MainActor @Sendable () -> Bool = { true },
        pictures: @escaping PersonSweep.KeepPicture
    ) -> PersonSweep {
        let store = PersonFactsStore(
            service: PersonStub(PersonStub.bachRules).service,
            cacheURL: FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json"))
        return PersonSweep(store: store, isConnectionGood: connection, sleep: { _ in }, pictures: pictures)
    }

    @Test func aPersonIsDoneOnlyWithTheirPicture() async throws {
        let bach = Person.composer("Johann Sebastian Bach")
        let picture = Answer()
        let sweep = bachSweep { _, _ in await picture.wait() }
        sweep.start([bach])
        try await settle { picture.isAsked && !sweep.isRunning }
        // The check is over and the picture still loads beside the pass.
        #expect(!sweep.isRunning)
        #expect(sweep.isWorking(on: .composer))
        #expect(!sweep.isWorking(on: .performer))
        #expect(sweep.counts[.composer] == LookupCount(done: 0, total: 1))
        picture.give(.kept)
        await sweep.finish()
        #expect(sweep.counts[.composer] == LookupCount(done: 1, total: 1))
        try await settle { !sweep.isWorking(on: .composer) }
        #expect(!sweep.isWorking(on: .composer))
    }

    @Test func aFailedPictureStaysOpenUntilALaterPassAndAMissingOneDoesNot() async {
        let bach = Person.composer("Johann Sebastian Bach")
        let answers = Answers([.failed, .kept])
        let sweep = bachSweep { _, _ in answers.next() }
        sweep.start([bach])
        await sweep.finish()
        #expect(sweep.counts[.composer] == LookupCount(done: 0, total: 1))
        sweep.start([bach])
        await sweep.finish()
        #expect(sweep.counts[.composer] == LookupCount(done: 1, total: 1))

        let gone = bachSweep { _, _ in .missing }
        gone.start([bach])
        await gone.finish()
        #expect(gone.counts[.composer] == LookupCount(done: 1, total: 1))
        gone.start([bach])
        #expect(gone.counts[.composer] == LookupCount(done: 1, total: 1))
        await gone.finish()
    }

    @Test func peopleThatAPassLeftOpenWaitForAConnectionThatIsNotMetered() {
        let state = LookupJob.State.people(.idle, isRunning: false, suitsLongRuns: false, now: .now)
        #expect(state == .waiting(.metered))
    }

    // MARK: Dates

    @Test func theWorksOweTheirDatesAfterTheLastLookup() async throws {
        let stub = MusicBrainzStub()
        let gate = Latch()
        let asked = Latch()
        let fetch = stub.fetch
        let wikidata = Wikidata(
            fetch: { request in
                asked.open()
                while !gate.isOpen { try await Task.sleep(for: .milliseconds(5)) }
                return try await fetch(request)
            }, pacer: Pacer(interval: 0))
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: wikidata, cacheURL: EnrichmentTests.cacheURL())
        let pass = Task { await enrichment.enrich(EnrichmentTests.index) }
        try await settle { asked.isOpen && enrichment.count?.done == 5 && enrichment.progress?.source == .wikidata }
        #expect(enrichment.count == LookupCount(done: 5, total: 5))
        #expect(enrichment.wikidataCount == LookupCount(done: 4, total: 5))
        #expect(enrichment.progress?.source == .wikidata)
        #expect(enrichment.progress?.done == 4)
        #expect(enrichment.progress?.total == 5)
        #expect(!enrichment.hasAllDates)
        gate.open()
        await pass.value
        #expect(enrichment.wikidataCount == LookupCount(done: 5, total: 5))
        #expect(enrichment.hasAllDates)
        enrichment.stop()
        #expect(!enrichment.hasAllDates)
    }

    @Test func aFailedDateLookupLeavesTheWorksOpen() async {
        let silent = Wikidata(fetch: { _ in .init(data: Data(), status: 503) }, pacer: Pacer(interval: 0))
        let works = Enrichment(
            musicBrainz: MusicBrainzStub().musicBrainz, wikidata: silent, cacheURL: EnrichmentTests.cacheURL())
        await works.enrich(EnrichmentTests.index)
        #expect(works.count == LookupCount(done: 5, total: 5))
        #expect(!works.hasAllDates)
    }

    @Test func untaggedAlbumsDoNotBecomeWorksInEitherCount() async {
        let stub = MusicBrainzStub()
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
        let index = WorkIndex(songs: [
            EnrichmentTests.song("1", composer: "Vivaldi", work: "Summer", workID: MusicBrainzStub.summer),
            Song(id: "2", title: "Track", album: "Album", albumId: "album", displayComposer: "Vivaldi"),
        ])
        await enrichment.enrich(index)
        #expect(enrichment.count == LookupCount(done: 1, total: 1))
        #expect(enrichment.wikidataCount == LookupCount(done: 1, total: 1))
        #expect(stub.requests == ["work/\(MusicBrainzStub.summer)"])
    }

    @Test func aLibraryWithoutComposersHasNoWorkToLookUp() async {
        let stub = MusicBrainzStub()
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
        await enrichment.enrich(WorkIndex(songs: [Song(id: "1", title: "Track")]))
        #expect(enrichment.count == LookupCount(done: 0, total: 0))
        #expect(enrichment.hasAllDates)
    }

    @Test func aJobIsDoneWithoutWorkButNotWhileItOwesMore() async throws {
        let empty = job(.performers, 0, 0, .idle)
        #expect(empty.isDone)
        #expect(empty.trail == "Done")
        #expect(empty.share == 1)

        var works = job(.works, 5, 5)
        works.owesMore = true
        #expect(!works.isDone)
        #expect(reading(works).current == works)
        let passes = Passes(reading(works))
        let progress = LookupProgress(defaults: try makeDefaults())
        progress.settle = .milliseconds(10)
        progress.appear = .milliseconds(10)
        progress.attach("a") { passes.reading }
        try await settle { progress.job != nil }
        #expect(progress.isUnfinished)
        passes.reading = reading(empty)
        try await settle { !progress.isUnfinished }
        #expect(!progress.isUnfinished)

        // Dates can be open while no tagged work is counted. Nothing divides by zero then.
        var dates = job(.works, 0, 0)
        dates.owesMore = true
        #expect(dates.share == 0)
        #expect(dates.trail == "Waiting")
        #expect(reading(dates).current == nil)
        #expect(!reading(dates).isDone)
    }

    // MARK: The detail offline

    @Test(arguments: [.noNetwork, .serverDoesNotAnswer, .chosen] as [OfflineState.Cause])
    func theDetailKeepsItsCountsOfflineAndNamesTheCause(cause: OfflineState.Cause) {
        let online = reading(job(.composers, 34, 112), job(.covers, 96, 391, .waiting(.lowData)))
        let offline = online.paused(by: .offline(cause))
        #expect(offline.jobs.map(\.count) == online.jobs.map(\.count))
        #expect(offline.jobs.map(\.trail) == ["Waiting, 34 of 112", "Done", "Done", "Done", "Waiting, 96 of 391"])
        #expect(offline.waits.map(\.reason) == [OfflineState.offline(cause).line ?? ""])
        // The offline line has the place of the lookup line.
        #expect(offline.current == nil)
        #expect(online.paused(by: .online) == online)
    }

    @Test func theAppKeepsTheReadingWhileItStaysOffline() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults = try makeDefaults()
        let store = CredentialStore(defaults: defaults)
        defer {
            store.clear()
            try? FileManager.default.removeItem(at: root)
        }
        let login = ServerCredentials(
            url: try #require(URL(string: "https://music.example.org")), username: "listener", password: "fixture")
        let song = Song(
            id: "a", title: "Movement", album: "disc", albumId: "disc", coverArt: "al-disc",
            genre: "Classical", works: [.init(name: "Sonata")])
        let cache = root.appending(path: "library.json")
        try LibraryCache(server: login.url, username: login.username, syncedAt: .now, songs: [song]).write(to: cache)
        try store.save(login)
        defaults.set(true, forKey: Setting.staysOffline.rawValue)
        let model = AppModel(
            store: store, library: Library(cacheURL: cache, defaults: defaults),
            listener: ListenerData(folder: root.appending(path: "listeners")), defaults: defaults,
            trackStore: TrackStore(
                cacheFolder: root.appending(path: "tracks"), downloadFolder: root.appending(path: "downloads"),
                defaults: defaults))
        await model.library.load(for: login)
        let reading = try #require(model.lookupReading)
        #expect(reading.jobs.map(\.kind) == LookupJob.Kind.allCases)
        #expect(reading.jobs.last?.count == LookupCount(done: 0, total: 1))
        #expect(reading.waits == [.offline(.chosen)])
        #expect(model.statusLine == .offline(.offline(.chosen)))
    }

    @Test func theCoversCountMissingDiscsAndSettleTheOnesWithoutAnImage() async throws {
        let tests = CoverArtTests()
        let songs = (1...3).map { CoverArtTests.song("\($0)", album: "album \($0)", cover: "al-\($0)") }
        // The server has no image for the third disc.
        for index in 1...2 { tests.server.covers["al-\(index)"] = try CoverArtTests.png() }
        tests.server.isDown = true
        let covers = tests.makeCovers(try tests.makeStore(), songs: songs)
        #expect(covers.count == LookupCount(done: 0, total: 3))
        #expect(covers.isChecked)
        await covers.idle()
        #expect(covers.isUnanswered)
        #expect(!covers.isFetching)
        #expect(covers.count == LookupCount(done: 0, total: 3))

        tests.server.isDown = false
        covers.keepAll()
        await covers.idle()
        #expect(!covers.isUnanswered)
        #expect(covers.count == LookupCount(done: 3, total: 3))
        // A full sync fetches the covers again and opens nothing.
        covers.keepAll(full: true)
        #expect(covers.count == LookupCount(done: 3, total: 3))
        await covers.idle()
        covers.clear()
        #expect(covers.count == LookupCount(done: 0, total: 3))
        covers.attach(nil)
        #expect(covers.count == nil)
    }

    @Test func aCoverWhoseFileIsGoneIsOpen() async throws {
        let tests = CoverArtTests()
        let songs = (1...2).map { CoverArtTests.song("\($0)", album: "album \($0)", cover: "al-\($0)") }
        tests.server.covers = ["al-1": try CoverArtTests.png(.red), "al-2": try CoverArtTests.png(.blue)]
        let store = try tests.makeStore()
        let first = tests.makeCovers(store, songs: songs)
        await first.idle()
        #expect(first.count == LookupCount(done: 2, total: 2))

        store.remove(named: ImageStore.contentName(try CoverArtTests.png(.red)))
        await store.loaded()
        tests.server.isDown = true
        first.plan(classical: songs, library: songs)
        #expect(first.count == LookupCount(done: 1, total: 2))
        await first.idle()
        #expect(first.count == LookupCount(done: 1, total: 2))

        // At a launch the links load before the store knows its files. The count takes the links, but it is not final
        // until the pass has looked for each file.
        let launched = try tests.makeStore()
        try #require(!launched.isLoaded)
        let second = tests.makeCovers(launched, songs: songs)
        #expect(second.count == LookupCount(done: 2, total: 2))
        #expect(!second.isChecked)
        await second.idle()
        #expect(second.count == LookupCount(done: 1, total: 2))

        tests.server.isDown = false
        second.keepAll()
        await second.idle()
        #expect(second.count == LookupCount(done: 2, total: 2))
        #expect(second.isChecked)
    }

    @Test func onlyASureAnswerSettlesACoverWithoutAnImage() async throws {
        func failure(_ code: Int) -> Data {
            Data(
                #"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":\#(code)}}}"#.utf8)
        }
        let answers: [(answer: (status: Int, body: Data, type: String?), isSure: Bool)] = [
            ((404, Data(), nil), true), ((410, Data(), nil), true),
            ((200, failure(70), "application/json"), true), ((200, Data("broken".utf8), "image/jpeg"), true),
            ((500, Data(), nil), false), ((503, Data(), nil), false), ((429, Data(), nil), false),
            ((200, failure(0), "application/json"), false),
            ((200, Data("<html>Sign in</html>".utf8), "text/html"), false),
        ]
        for (answer, isSure) in answers {
            let tests = CoverArtTests()
            let songs = (1...2).map { CoverArtTests.song("\($0)", album: "album \($0)", cover: "al-\($0)") }
            tests.server.covers["al-1"] = try CoverArtTests.png()
            tests.server.faults["al-2"] = answer
            let covers = tests.makeCovers(try tests.makeStore(), songs: songs)
            await covers.idle()
            #expect(covers.count == LookupCount(done: isSure ? 2 : 1, total: 2), "HTTP \(answer.status)")
            #expect(covers.isUnanswered == !isSure)
            guard !isSure else { continue }
            tests.server.faults = [:]
            tests.server.covers["al-2"] = try CoverArtTests.png(.blue)
            covers.keepAll()
            await covers.idle()
            #expect(covers.count == LookupCount(done: 2, total: 2))
            #expect(!covers.isUnanswered)
        }
    }
}

/// Opens once, from any thread.
private final class Latch: Sendable {
    private let opened = Mutex(false)
    var isOpen: Bool { opened.withLock { $0 } }
    func open() { opened.withLock { $0 = true } }
}

/// A picture download that waits for the test.
@MainActor private final class Answer {
    private(set) var isAsked = false
    private var result: PictureKeep?

    func give(_ result: PictureKeep) { self.result = result }

    func wait() async -> PictureKeep {
        isAsked = true
        while true {
            if let result { return result }
            do { try await Task.sleep(for: .milliseconds(5)) } catch { return .failed }
        }
    }
}

/// The results of picture downloads, in order.
@MainActor private final class Answers {
    private var results: [PictureKeep]
    init(_ results: [PictureKeep]) { self.results = results }
    func next() -> PictureKeep { results.isEmpty ? .failed : results.removeFirst() }
}

/// The passes of the app, as the line reads them.
@MainActor @Observable
private final class Passes {
    var reading: LookupReading?
    init(_ reading: LookupReading?) { self.reading = reading }
}
