import Foundation
import Testing

@testable import Klassik

/// The works pass goes on by itself after a failure, with the growing wait of ADR 0042.
@MainActor
struct EnrichmentRetryTests {
    @MainActor private final class Connection {
        var isGood = true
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
            isConnectionGood: { connection.isGood }, sleep: { await held.sleep($0) })
    }

    @Test func theWorksGoOnByThemselvesAfterAGrowingWait() async {
        for _ in 0..<3 { stub.fail(Self.summer, status: 500) }
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        for wait in [60, 120, 240] {
            #expect(await held.next() == wait)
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

    @Test func aSettledWorkShortensTheNextWait() async {
        for _ in 0..<2 { stub.fail(Self.summer, status: 500) }
        stub.fail("artist/\(MusicBrainzStub.vivaldi)", status: 500)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        // The third pass settles the work, then the life dates of its composer fail.
        for wait in [60, 120, 60] {
            #expect(await held.next() == wait)
            let retry = enrichment.retry
            held.end()
            await retry?.value
        }
        #expect(enrichment.hasAllDates)
        #expect(enrichment.composer(named: "Antonio Vivaldi")?.born == 1678)
    }

    @Test func nothingIsSentWithoutAConnectionAndTheWaitDoesNotGrow() async {
        for _ in 0..<2 { stub.fail(Self.summer, status: 500) }
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        let sent = stub.requests.count
        connection.isGood = false
        #expect(await held.next() == 60)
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
        #expect(await held.next() == 120)
        enrichment.forgetCount()
    }

    @Test func aPullDuringTheWaitRunsAtOnceAndReplacesIt() async {
        stub.fail(Self.summer, status: 500)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        #expect(await held.next() == 60)
        let waiting = enrichment.retry
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.hasAllDates)
        #expect(enrichment.retry == nil)
        let sent = stub.requests.count
        await waiting?.value
        #expect(stub.requests.count == sent)
    }

    @Test func signingOutEndsTheWait() async {
        stub.fail(Self.summer, status: 500)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        #expect(await held.next() == 60)
        let waiting = enrichment.retry
        let sent = stub.requests.count
        enrichment.forgetCount()
        #expect(enrichment.retry == nil)
        await waiting?.value
        #expect(stub.requests.count == sent)
        #expect(enrichment.count == nil)
    }

    @Test func datesThatWikidataDidNotAnswerAreAskedAgain() async {
        stub.fail("sparql?\(MusicBrainzStub.nocturne)", status: 503)
        let enrichment = makeEnrichment()
        await enrichment.enrich(EnrichmentTests.index)
        #expect(!enrichment.hasAllDates)
        #expect(await held.next() == 60)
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
