import Foundation
import Synchronization
import Testing

@testable import Klassik

/// The works pass goes on by itself after a failure, with a growing wait.
/// The time limit cancels a wait for a sleep that never comes, so that such a test fails and does not hang.
@Suite(.timeLimit(.minutes(1)))
@MainActor
struct EnrichmentRetryTests {
    @MainActor private final class Connection {
        var isGood = true
    }

    /// The library that the app shows now.
    @MainActor private final class Shown {
        var index = EnrichmentTests.index
    }

    private let stub = MusicBrainzStub()
    private let held = HeldSleep()
    private let connection = Connection()
    private static let summer = "work/\(MusicBrainzStub.summerFirstMovement)"

    private func makeEnrichment() -> Enrichment {
        let held = held
        let connection = connection
        return Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL(),
            isConnectionGood: { connection.isGood }, sleep: { await held.sleep($0) },
            now: { Date(timeIntervalSince1970: 0) })
    }

    /// A pass asks for a failed work once more after the others.
    private func failPasses(_ passes: Int, at key: String) {
        for _ in 0..<(2 * passes) { stub.fail(key, status: 500) }
    }

    /// The seconds that the retry of the last pass waits. Without a retry no sleep comes, so the test ends here.
    private func nextWait(of enrichment: Enrichment) async throws -> Int? {
        try #require(enrichment.retry != nil)
        return await held.next()
    }

    @Test func theWorksGoOnByThemselvesAfterAGrowingWait() async throws {
        failPasses(3, at: Self.summer)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        for wait in [60, 120, 240] {
            #expect(try await nextWait(of: enrichment) == wait)
            // The line says that the works wait, and Settings offers its button.
            #expect(!enrichment.isBusy)
            #expect(enrichment.lastError != nil)
            #expect(enrichment.count?.total == 5)
            #expect(enrichment.composed(EnrichmentTests.work("Summer")) == nil)
            let retry = enrichment.retry
            held.end()
            await retry?.value
        }
        #expect(enrichment.composed(EnrichmentTests.work("Summer"))?.span == YearSpan(1723))
        #expect(enrichment.count == LookupCount(done: 5, total: 5))
        #expect(enrichment.hasAllDates)
        #expect(enrichment.lastError == nil)
        #expect(enrichment.retry == nil)
    }

    @Test func theWaitDoublesUpToAnHour() {
        let waits = [0, 1, 2, 3, 4, 5, 6, 7, 500].map { PersonSweep.backOffSeconds(afterFailures: $0) }
        #expect(waits == [0, 60, 120, 240, 480, 960, 1920, 3600, 3600])
    }

    @Test func aSettledWorkShortensTheNextWait() async throws {
        failPasses(2, at: Self.summer)
        // The third pass settles Summer, but the Wikidata query stays open.
        for _ in 0..<3 { stub.fail("sparql?\(MusicBrainzStub.nocturne)", status: 503) }
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        // The third pass settles the work, but Wikidata does not answer.
        for wait in [60, 120, 60] {
            #expect(try await nextWait(of: enrichment) == wait)
            let retry = enrichment.retry
            held.end()
            await retry?.value
        }
        #expect(enrichment.hasAllDates)
        #expect(
            enrichment.composed(EnrichmentTests.work("Nocturne in E-flat major, Op. 9 No. 2"))?.span == YearSpan(1832))
    }

    @Test func nothingIsSentWithoutAConnectionAndTheWaitDoesNotGrow() async throws {
        failPasses(2, at: Self.summer)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        let sent = stub.requests.count
        connection.isGood = false
        #expect(try await nextWait(of: enrichment) == 60)
        held.end()
        for _ in 0..<3 {
            #expect(await held.next() == 30)
            #expect(stub.requests.count == sent)
            held.end()
        }
        #expect(await held.next() == 30)
        connection.isGood = true
        let retry = enrichment.retry
        held.end()
        await retry?.value
        #expect(stub.requests.count > sent)
        // The second failure of MusicBrainz, however long the connection was gone.
        #expect(try await nextWait(of: enrichment) == 120)
        enrichment.stop()
    }

    @Test func aPullDuringTheWaitRunsAtOnceAndReplacesIt() async throws {
        failPasses(1, at: Self.summer)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        #expect(try await nextWait(of: enrichment) == 60)
        let waiting = enrichment.retry
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.hasAllDates)
        #expect(enrichment.retry == nil)
        let sent = stub.requests.count
        await waiting?.value
        #expect(stub.requests.count == sent)
    }

    @Test func automaticReconnectionsKeepAServiceRetry() async throws {
        failPasses(2, at: Self.summer)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        #expect(try await nextWait(of: enrichment) == 60)
        #expect(enrichment.musicBrainzRetryAt == Date(timeIntervalSince1970: 60))
        let waiting = enrichment.retry
        let sent = stub.requests.count
        for _ in 0..<4 {
            connection.isGood = false
            enrichment.connectionLost()
            connection.isGood = true
            await enrichment.enrich(EnrichmentTests.index, start: .automatic)
            #expect(stub.requests.count == sent)
        }
        held.end()
        await waiting?.value
        #expect(try await nextWait(of: enrichment) == 120)
        enrichment.stop()
    }

    @Test func aConnectionFailureWaitEndsOnReconnect() async throws {
        let failures = Mutex(2)
        let fetch = stub.fetch
        let held = held
        let connection = connection
        let musicBrainz = MusicBrainz(
            fetch: { request in
                let fails = failures.withLock { count in
                    guard count > 0 else { return false }
                    count -= 1
                    return true
                }
                if fails { throw URLError(.networkConnectionLost) }
                return try await fetch(request)
            }, pacer: Pacer(interval: 0))
        let enrichment = Enrichment(
            musicBrainz: musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL(),
            isConnectionGood: { connection.isGood }, sleep: { await held.sleep($0) })
        await enrichment.enrich(EnrichmentTests.index)
        #expect(try await nextWait(of: enrichment) == 60)
        let waiting = enrichment.retry
        connection.isGood = false
        enrichment.connectionLost()
        connection.isGood = true
        await enrichment.enrich(EnrichmentTests.index, start: .automatic)
        await waiting?.value
        #expect(enrichment.hasAllDates)
        #expect(enrichment.musicBrainzRetryAt == nil)
    }

    @Test func aListenerCanTryAgainAfterChoosingOnline() async throws {
        failPasses(1, at: Self.summer)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        #expect(try await nextWait(of: enrichment) == 60)
        let waiting = enrichment.retry
        connection.isGood = false
        enrichment.connectionLost()
        connection.isGood = true
        await enrichment.enrich(EnrichmentTests.index)
        await waiting?.value
        #expect(enrichment.hasAllDates)
        #expect(enrichment.retry == nil)
        #expect(enrichment.musicBrainzRetryAt == nil)
    }

    @Test func datesGoOnWhileMusicBrainzWaits() async {
        let hold = HeldSleep()
        let dateHold = HeldSleep()
        let fetch = stub.fetch
        let summer = Self.summer
        let refused = Mutex(false)
        let clock = SteppingClock()
        let musicBrainz = MusicBrainz(
            fetch: { request in
                if Enrichment.stubKey(request.url!) == summer {
                    let first = refused.withLock { value in
                        guard !value else { return false }
                        value = true
                        return true
                    }
                    if first { return .init(data: Data(), status: 503, retryAfter: 30) }
                }
                return try await fetch(request)
            },
            pacer: Pacer(
                interval: 0,
                sleep: { duration in
                    await hold.sleep(duration)
                    clock.advance(duration)
                }, now: { clock.now }))
        let wikidata = Wikidata(
            fetch: { request in
                await dateHold.sleep(.seconds(1))
                return try await fetch(request)
            }, pacer: Pacer(interval: 0))
        let index = WorkIndex(songs: [
            EnrichmentTests.song(
                "1", composer: "Frédéric Chopin", work: "Nocturne", workID: MusicBrainzStub.nocturne),
            EnrichmentTests.song(
                "2", composer: "Antonio Vivaldi", work: "Summer", workID: MusicBrainzStub.summerFirstMovement),
        ])
        let enrichment = Enrichment(
            musicBrainz: musicBrainz, wikidata: wikidata, cacheURL: EnrichmentTests.cacheURL())
        let nocturne = index.composers.flatMap(\.works).first { $0.title == "Nocturne" }!
        enrichment.prefer(work: nocturne.id)
        let pass = Task { await enrichment.enrich(index) }
        #expect(await hold.next() == 30)
        #expect(await dateHold.next() == 1)
        #expect(enrichment.datesRunning)
        dateHold.end()
        let deadline = ContinuousClock.now + .seconds(2)
        while enrichment.composed(nocturne) == nil, ContinuousClock.now < deadline {
            await Task.yield()
        }
        #expect(enrichment.composed(nocturne)?.span == YearSpan(1832))
        #expect(enrichment.count == LookupCount(done: 1, total: 2))
        #expect(enrichment.wikidataCount == LookupCount(done: 1, total: 2))
        hold.end()
        await pass.value
        #expect(enrichment.hasAllDates)
    }

    @Test func aListenerSharesTheRunningDateQuery() async throws {
        let hold = HeldSleep()
        let fetch = stub.fetch
        let wikidata = Wikidata(
            fetch: { request in
                await hold.sleep(.seconds(1))
                return try await fetch(request)
            }, pacer: Pacer(interval: 0))
        let index = WorkIndex(songs: [
            EnrichmentTests.song(
                "1", composer: "Frédéric Chopin", work: "Nocturne", workID: MusicBrainzStub.nocturne)
        ])
        let work = try #require(index.composers.first?.works.first)
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: wikidata, cacheURL: EnrichmentTests.cacheURL())
        let pass = Task { await enrichment.enrich(index) }
        #expect(await hold.next() == 1)
        let candidate = WorkCandidate(id: MusicBrainzStub.nocturne, title: work.title, score: 100)
        let manual = Task { await enrichment.confirm(candidate, for: work) }
        await Task.yield()
        #expect(enrichment.datesRunning)
        #expect(enrichment.wikidataRequests == 1)
        hold.end()
        await pass.value
        await manual.value
        #expect(enrichment.wikidataRequests == 1)
        #expect(enrichment.composed(work)?.span == YearSpan(1832))
        #expect(!enrichment.datesRunning)
    }

    @Test func refreshDiscardsTheOldDateAnswer() async throws {
        let hold = HeldSleep()
        let calls = Mutex(0)
        let fetch = stub.fetch
        let wikidata = Wikidata(
            fetch: { request in
                let first = calls.withLock { count in
                    count += 1
                    return count == 1
                }
                if first {
                    await hold.sleep(.seconds(1))
                    return try await fetch(request)
                }
                return .init(data: Data("{\"results\":{\"bindings\":[]}}".utf8), status: 200)
            }, pacer: Pacer(interval: 0))
        let index = WorkIndex(songs: [
            EnrichmentTests.song(
                "1", composer: "Frédéric Chopin", work: "Nocturne", workID: MusicBrainzStub.nocturne)
        ])
        let work = try #require(index.composers.first?.works.first)
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: wikidata, cacheURL: EnrichmentTests.cacheURL())
        let pass = Task { await enrichment.enrich(index) }
        #expect(await hold.next() == 1)
        let refresh = Task { await enrichment.lookUpAgain(work) }
        let deadline = ContinuousClock.now + .seconds(2)
        while enrichment.musicBrainzRequests < 2, ContinuousClock.now < deadline {
            await Task.yield()
        }
        #expect(enrichment.musicBrainzRequests == 2)
        hold.end()
        await refresh.value
        await pass.value
        #expect(enrichment.wikidataRequests == 2)
        #expect(enrichment.composed(work) == nil)
        #expect(enrichment.hasAllDates)
        enrichment.stop()
    }

    @Test func signingOutEndsTheWait() async throws {
        failPasses(1, at: Self.summer)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        #expect(try await nextWait(of: enrichment) == 60)
        let waiting = enrichment.retry
        let sent = stub.requests.count
        enrichment.stop()
        #expect(enrichment.retry == nil)
        await waiting?.value
        #expect(stub.requests.count == sent)
        #expect(enrichment.count == nil)
    }

    @Test func signingOutDropsTheQueuedPass() async {
        let hold = HeldSleep()
        let summer = Self.summer
        let fetch = stub.fetch
        let held = held
        let musicBrainz = MusicBrainz(
            fetch: { request in
                if Enrichment.stubKey(request.url!) == summer { await hold.sleep(.seconds(1)) }
                return try await fetch(request)
            }, pacer: Pacer(interval: 0))
        let enrichment = Enrichment(
            musicBrainz: musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL(),
            sleep: { await held.sleep($0) })
        let vivaldi = WorkIndex(songs: [
            EnrichmentTests.song(
                "1", composer: "Antonio Vivaldi", work: "Summer", workID: MusicBrainzStub.summerFirstMovement)
        ])
        let pass = Task { await enrichment.enrich(vivaldi) }
        #expect(await hold.next() == 1)
        // A pull during the pass queues the next one, with Chopin.
        await enrichment.enrich(EnrichmentTests.index)
        enrichment.stop()
        hold.end()
        await pass.value
        #expect(!stub.requests.contains { $0.contains("Chopin") })
        #expect(enrichment.count == nil)
        #expect(enrichment.retry == nil)
        #expect(!enrichment.isBusy)
    }

    /// Holds each answer about the movement of "Summer". Its work and Wikidata come after it.
    private func makeHeldEnrichment(_ hold: HeldSleep) -> Enrichment {
        let summer = Self.summer
        let fetch = stub.fetch
        let held = held
        let musicBrainz = MusicBrainz(
            fetch: { request in
                let answer = try await fetch(request)
                if Enrichment.stubKey(request.url!) == summer { await hold.sleep(.seconds(1)) }
                return answer
            }, pacer: Pacer(interval: 0))
        return Enrichment(
            musicBrainz: musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL(),
            sleep: { await held.sleep($0) })
    }

    @Test func aStopEndsTheRunningPass() async {
        let hold = HeldSleep()
        let enrichment = makeHeldEnrichment(hold)
        let pass = Task { await enrichment.enrich(EnrichmentTests.index) }
        #expect(await hold.next() == 1)
        let sent = stub.requests.count
        enrichment.stop()
        await pass.value
        #expect(stub.requests.count == sent)
        #expect(!enrichment.isBusy)
        #expect(enrichment.lastError == nil)
        #expect(enrichment.count == nil)
        #expect(!enrichment.hasAllDates)
        #expect(enrichment.retry == nil)
    }

    @Test func aPassAfterAStopRunsToItsEnd() async {
        let hold = HeldSleep()
        let enrichment = makeHeldEnrichment(hold)
        let pass = Task { await enrichment.enrich(EnrichmentTests.index) }
        #expect(await hold.next() == 1)
        enrichment.stop()
        // The stopped pass still waits for its last answer, so this one starts after it.
        await enrichment.enrich(EnrichmentTests.index)
        #expect(await hold.next() == 1)
        hold.end()
        await pass.value
        #expect(enrichment.count == LookupCount(done: 5, total: 5))
        #expect(enrichment.hasAllDates)
        #expect(enrichment.retry == nil)
    }

    @Test func theRetryFollowsTheLibraryOfNow() async throws {
        failPasses(1, at: Self.summer)
        let shown = Shown()
        let held = held
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL(),
            currentIndex: { shown.index }, sleep: { await held.sleep($0) })
        await enrichment.enrich(EnrichmentTests.index)
        #expect(try await nextWait(of: enrichment) == 60)
        // An edit of the classical filter keeps Vivaldi out during the wait.
        shown.index = WorkIndex(songs: [
            EnrichmentTests.song("2", composer: "Frédéric Chopin", work: "Étude in C major, Op. 10 No. 1")
        ])
        let sent = stub.requests.count
        let retry = enrichment.retry
        held.end()
        await retry?.value
        #expect(!stub.requests.dropFirst(sent).contains(Self.summer))
        #expect(enrichment.count == LookupCount(done: 1, total: 1))
        #expect(enrichment.hasAllDates)
    }

    @Test func aFailedWorkLetsTheOthersGoFirst() async throws {
        failPasses(3, at: "work?\"op. 10 no. 1\" AND artist:\"Chopin\"")
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        for wait in [60, 120, 240] {
            #expect(enrichment.count == LookupCount(done: 4, total: 5))
            #expect(enrichment.wikidataCount == LookupCount(done: 4, total: 5))
            #expect(enrichment.composed(EnrichmentTests.work("Summer"))?.span == YearSpan(1723))
            #expect(enrichment.link(of: EnrichmentTests.work("Étude in C major, Op. 10 No. 1")) == .pending)
            #expect(try await nextWait(of: enrichment) == wait)
            let retry = enrichment.retry
            held.end()
            await retry?.value
        }
        #expect(enrichment.composed(EnrichmentTests.work("Étude in C major, Op. 10 No. 1"))?.span == YearSpan(1829))
        #expect(enrichment.hasAllDates)
        #expect(enrichment.retry == nil)
    }

    @Test func aShortFailureNeedsNoSecondPass() async {
        stub.fail(Self.summer, status: 500)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.hasAllDates)
        #expect(enrichment.lastError == nil)
        #expect(!enrichment.musicBrainzFailed)
        #expect(enrichment.retry == nil)
    }

    /// An outage costs a few requests, and the work that the listener opened is the first one after it.
    @Test func anOutageEndsThePassEarlyAndKeepsTheOrder() async throws {
        let isDown = Mutex(true)
        let fetch = stub.fetch
        let held = held
        let answer: Web.Fetch = { request in
            if isDown.withLock({ $0 }) { return .init(data: Data(), status: 500) }
            return try await fetch(request)
        }
        let enrichment = Enrichment(
            musicBrainz: MusicBrainz(fetch: answer, pacer: Pacer(interval: 0)), wikidata: stub.wikidata,
            cacheURL: EnrichmentTests.cacheURL(), sleep: { await held.sleep($0) })
        enrichment.prefer(work: EnrichmentTests.work("Nocturne in E-flat major, Op. 9 No. 2").id)
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.musicBrainzRequests == 2)
        #expect(enrichment.count == LookupCount(done: 0, total: 5))
        #expect(enrichment.summary(of: EnrichmentTests.index).unmatched.isEmpty)
        #expect(try await nextWait(of: enrichment) == 60)
        isDown.withLock { $0 = false }
        let retry = enrichment.retry
        held.end()
        await retry?.value
        #expect(stub.requests.first == "work?\"op. 9 no. 2\" AND artist:\"Chopin\"")
        #expect(enrichment.hasAllDates)
    }

    @Test func aThrottleDoesNotEndThePass() async {
        for _ in 0..<2 { stub.fail(Self.summer, status: 503) }
        let clock = SteppingClock()
        let enrichment = Enrichment(
            musicBrainz: MusicBrainz(fetch: stub.fetch, pacer: clock.pacer), wikidata: stub.wikidata,
            cacheURL: EnrichmentTests.cacheURL())
        await enrichment.enrich(EnrichmentTests.index)
        #expect(stub.requests.count(where: { $0 == Self.summer }) == 3)
        #expect(clock.sleeps == [.seconds(2), .seconds(4)])
        #expect(enrichment.hasAllDates)
        #expect(enrichment.retry == nil)
    }

    @Test func aLongHoldEndsThePassAndTheRetryWaitsForItsEnd() async throws {
        let clock = SteppingClock()
        let held = held
        let enrichment = Enrichment(
            musicBrainz: MusicBrainz(
                fetch: { _ in .init(data: Data(), status: 503, retryAfter: 600) }, pacer: clock.pacer),
            wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL(), sleep: { await held.sleep($0) })
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.musicBrainzRequests == 1)
        #expect(clock.sleeps.isEmpty)
        #expect(try await nextWait(of: enrichment) == 600)
        enrichment.stop()
    }

    @Test func anOpenedWorkMovesAheadOfTheFirstRowsDuringThePass() async {
        let hold = HeldSleep()
        let enrichment = makeHeldEnrichment(hold)
        let summer = EnrichmentTests.work("Summer")
        let etude = EnrichmentTests.work("Étude in C major, Op. 10 No. 1")
        let nocturne = EnrichmentTests.work("Nocturne in E-flat major, Op. 9 No. 2")
        enrichment.preferLibraryWorks([summer.id, etude.id])
        let pass = Task { await enrichment.enrich(EnrichmentTests.index) }
        #expect(await hold.next() == 1)
        enrichment.prefer(work: nocturne.id)
        hold.end()
        await pass.value
        let sent = stub.requests
        #expect(sent.first == Self.summer)
        let opened = sent.firstIndex(of: "work?\"op. 9 no. 2\" AND artist:\"Chopin\"")
        let firstRow = sent.firstIndex(of: "work?\"op. 10 no. 1\" AND artist:\"Chopin\"")
        if let opened, let firstRow {
            #expect(opened < firstRow)
        } else {
            Issue.record("Both works must be looked up")
        }
        #expect(enrichment.hasAllDates)
    }

    @Test func datesThatWikidataDidNotAnswerAreAskedAgain() async throws {
        stub.fail("sparql?\(MusicBrainzStub.nocturne)", status: 503)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        #expect(!enrichment.hasAllDates)
        #expect(try await nextWait(of: enrichment) == 60)
        let sent = stub.requests.count
        let retry = enrichment.retry
        held.end()
        await retry?.value
        // Only the open query goes out again.
        #expect(stub.requests.count == sent + 1)
        #expect(enrichment.hasAllDates)
        #expect(enrichment.retry == nil)
    }
}
