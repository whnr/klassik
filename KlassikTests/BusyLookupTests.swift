import Foundation
import Synchronization
import Testing

@testable import Klassik

@MainActor
struct BusyLookupTests {
    private struct Result {
        var rate: Double
        var longestWait: Duration
        var requests: Int
    }

    /// The same random answers and the whole works pass, including its retry waits.
    /// Without the zone, Pacer keeps the exponential policy of 0.34.0.
    private func simulate(refused: UInt64, zone: String?) async throws -> Result {
        let clock = SteppingClock()
        let seed = Mutex<UInt64>(42)
        let index = WorkIndex(
            songs: (0..<200).map { number in
                EnrichmentTests.song(
                    String(number), composer: "Composer \(number)", work: "Work \(number)",
                    workID: String(format: "00000000-0000-4000-8000-%012d", number))
            })
        let fetch: Web.Fetch = { request in
            let sample = seed.withLock { value in
                value = value &* 6_364_136_223_846_793_005 &+ 1
                return (value >> 32) % 100
            }
            if sample < refused {
                return .init(data: Data(), status: 503, retryAfter: 1, rateLimitZone: zone)
            }
            let id = try #require(request.url?.lastPathComponent)
            let body = """
                {"id":"\(id)","title":"Work","relations":[{"type":"composer","begin":"1800"}]}
                """
            return .init(data: Data(body.utf8), status: 200)
        }
        let start = clock.now
        let enrichment = Enrichment(
            musicBrainz: MusicBrainz(fetch: fetch, pacer: clock.paced(every: 1.1)),
            wikidata: MusicBrainzStub().wikidata, cacheURL: EnrichmentTests.cacheURL(),
            sleep: { clock.advance($0) })
        await enrichment.enrich(index)
        for _ in 0..<300 {
            if enrichment.hasAllDates { break }
            let retry = try #require(enrichment.retry)
            await retry.value
        }
        #expect(enrichment.count == LookupCount(done: 200, total: 200))
        #expect(enrichment.hasAllDates)
        let elapsed = start.duration(to: clock.now).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        #expect(Double(enrichment.musicBrainzRequests - 1) <= seconds)
        return Result(
            rate: 200 * 60 / seconds, longestWait: clock.sleeps.max() ?? .zero,
            requests: enrichment.musicBrainzRequests)
    }

    @Test(arguments: [UInt64(40), 60, 85])
    func aBusyServiceKeepsSettlingWorks(refused: UInt64) async throws {
        let before = try await simulate(refused: refused, zone: nil)
        let after = try await simulate(refused: refused, zone: "global")
        print(
            "\(refused)% refused: \(before.rate) -> \(after.rate) works/min; "
                + "\(before.longestWait) -> \(after.longestWait)")
        #expect(after.requests == before.requests)
        #expect(after.rate > before.rate * 2)
        #expect(after.longestWait <= .seconds(3))
    }

    @Test func aGlobalOutageStillGetsALongHold() async throws {
        let clock = SteppingClock()
        let pacer = clock.paced(every: 1.1)
        let fetch: Web.Fetch = { _ in
            .init(data: Data(), status: 503, retryAfter: 1, rateLimitZone: "global")
        }
        await #expect(throws: Web.Failure.http(503)) {
            try await pacer.send(
                URLRequest(url: MusicBrainz.base), isThrottle: { $0.status == 503 }, fetch: fetch)
        }
        #expect(await pacer.hold == .seconds(120))
        #expect(clock.sleeps.count == 59)
        await pacer.connectionReturned()
        #expect(await pacer.hold == .seconds(1))
    }

    @Test func aShortGlobalRefusalHonorsRetryAfter() async throws {
        let clock = SteppingClock()
        let pacer = clock.paced(every: 1.1)
        let sent = Mutex(0)
        let fetch: Web.Fetch = { _ in
            let number = sent.withLock { value in
                value += 1
                return value
            }
            return number == 1
                ? .init(data: Data(), status: 503, retryAfter: 1, rateLimitZone: "global")
                : .init(data: Data(), status: 200)
        }
        let answer = try await pacer.send(
            URLRequest(url: MusicBrainz.base), isThrottle: { $0.status == 503 }, fetch: fetch)
        #expect(answer.status == 200)
        #expect(clock.sleeps == [.seconds(1.1)])
    }
}
