import Foundation
import Observation
import Testing

@testable import Klassik

/// The state that the lookup line gets: which job it names, why a job waits, and when the first pass is done.
@MainActor
struct LookupProgressTests {
    /// The passes of the app, as the line reads them.
    @MainActor @Observable private final class Passes {
        var reading: LookupReading?
        init(_ reading: LookupReading?) { self.reading = reading }
    }

    private func job(_ kind: LookupJob.Kind, _ done: Int, _ total: Int, _ state: LookupJob.State = .running)
        -> LookupJob
    {
        LookupJob(kind: kind, count: LookupCount(done: done, total: total), state: state)
    }

    /// The four jobs, all done but the given ones.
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
        #expect(all.current?.line == "Still looking up composers: 34 of 112.")
        #expect(
            reading(job(.performers, 57, 428), job(.covers, 1, 2)).current?.line
                == "Still looking up performers: 57 of 428.")
        #expect(reading(job(.works, 1130, 1384)).current?.line == "Still looking up works: 1,130 of 1,384.")
        #expect(reading(job(.covers, 380, 391)).current?.line == "Still loading covers: 380 of 391.")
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
            (.composers, .metered), (.performers, .metered), (.composers, .wikidata), (.performers, .wikidata),
            (.works, .musicBrainz), (.covers, .lowData), (.covers, .server),
        ] as [(LookupJob.Kind, LookupJob.Wait)])
    func aWaitingJobNamesItsReason(kind: LookupJob.Kind, wait: LookupJob.Wait) throws {
        let line = try #require(reading(job(kind, 34, 112, .waiting(wait))).current?.line)
        #expect(line.contains("wait"))
        #expect(line.hasSuffix(": 34 of 112."))
        #expect(!wait.reason.isEmpty)
    }

    @Test func onlyPeopleLeftOnAMeteredConnection() {
        let waiting = reading(
            job(.composers, 34, 112, .waiting(.metered)), job(.performers, 0, 428, .waiting(.metered)))
        #expect(waiting.current?.line == "Composers wait for a connection that is not metered: 34 of 112.")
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
        restarted.settle = .zero
        restarted.attach("a") { passes.reading }
        try await Task.sleep(for: .milliseconds(50))
        #expect(restarted.job == nil)
        #expect(!restarted.isUnfinished)
    }

    @Test func aShortFirstPassShowsNoLine() async throws {
        let passes = Passes(reading(job(.covers, 1, 2)))
        let progress = LookupProgress(defaults: try makeDefaults())
        progress.settle = .seconds(30)
        progress.attach("a") { passes.reading }
        #expect(progress.job == nil)
        passes.reading = reading()
        try await settle { !progress.isUnfinished }
        #expect(progress.job == nil)
    }

    @Test func aShortPauseDoesNotChangeTheLine() async throws {
        let passes = Passes(reading(job(.composers, 1, 3)))
        let progress = LookupProgress(defaults: try makeDefaults())
        progress.settle = .milliseconds(10)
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

    @Test func theSyncGoesFirstThenTheLookup() throws {
        let lookup = job(.composers, 34, 112)
        func line(_ phase: PullSync.Phase, _ job: LookupJob?, isOffline: Bool = false) -> StatusLineContent? {
            StatusLineContent.of(sync: phase, step: .reading, received: 500, lookup: job, isOffline: isOffline)
        }
        #expect(line(.idle, nil) == nil)
        #expect(line(.idle, lookup) == .lookup(lookup))
        #expect(line(.syncing, lookup) == .sync(["Syncing… 500 tracks"], isRunning: true, isSpoken: false))
        #expect(
            line(.done(background: true), lookup)
                == .sync(
                    ["Synced just now.", "Other info syncs in the background…"], isRunning: true, isSpoken: true))
        // Nothing runs after a failure or a sync that left nothing to do, so the line has no spinner then.
        #expect(line(.done(background: false), nil) == .sync(["Synced just now."], isRunning: false, isSpoken: true))
        guard case .sync(_, isRunning: false, isSpoken: true)? = line(.failed("No answer."), lookup) else {
            Issue.record("A failed sync must keep the line, without a spinner")
            return
        }
        // Offline, the offline line has the place.
        #expect(line(.idle, lookup, isOffline: true) == nil)
        #expect(line(.syncing, lookup, isOffline: true) == nil)
    }

    // MARK: The counts of the passes

    @Test func theWorksCountWhatTheCacheAlreadyHolds() async {
        let stub = MusicBrainzStub()
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
        #expect(enrichment.count == nil)
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.count == LookupCount(done: 5, total: 5))
        enrichment.forgetCount()
        #expect(enrichment.count == nil)
        // The second pass finds every work in the cache, so it starts at the end.
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.count == LookupCount(done: 5, total: 5))
        await enrichment.enrich(WorkIndex())
        #expect(enrichment.count == nil)
    }

    @Test func worksThatWaitForMusicBrainzStayOpen() async {
        let stub = MusicBrainzStub()
        stub.fail("work/\(MusicBrainzStub.summerFirstMovement)", status: 500)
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
        sweep.start([])
        #expect(sweep.counts.isEmpty)
        await sweep.finish()
    }

    @Test func theCoversCountMissingDiscsAndSettleTheOnesWithoutAnImage() async throws {
        let tests = CoverArtTests()
        let songs = (1...3).map { CoverArtTests.song("\($0)", album: "album \($0)", cover: "al-\($0)") }
        // The server has no image for the third disc.
        for index in 1...2 { tests.server.covers["al-\(index)"] = try CoverArtTests.png() }
        tests.server.isDown = true
        let covers = tests.makeCovers(try tests.makeStore(), songs: songs)
        #expect(covers.count == LookupCount(done: 0, total: 3))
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
        covers.attach(nil)
        #expect(covers.count == nil)
    }
}
