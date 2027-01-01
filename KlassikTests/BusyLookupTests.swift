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
    /// Without the zone, Pacer uses the exponential client-throttle policy.
    private func simulate(refused: UInt64, zone: String?, expectedRequests: Int) async throws -> Result {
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
            sleep: { clock.advance($0) }, now: { clock.date })
        await enrichment.enrich(index)
        // Every retry in this workload must send at least one request. The seed fixes the total request budget.
        while !enrichment.hasAllDates {
            let sent = enrichment.musicBrainzRequests
            try #require(sent < expectedRequests)
            let retry = try #require(enrichment.retry)
            await retry.value
            try #require(enrichment.musicBrainzRequests > sent)
        }
        #expect(enrichment.count == LookupCount(done: 200, total: 200))
        #expect(enrichment.hasAllDates)
        #expect(enrichment.musicBrainzRequests == expectedRequests)
        let elapsed = start.duration(to: clock.now).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        #expect(Double(enrichment.musicBrainzRequests - 1) <= seconds)
        return Result(
            rate: 200 * 60 / seconds, longestWait: clock.sleeps.max() ?? .zero,
            requests: enrichment.musicBrainzRequests)
    }

    @Test(arguments: [(UInt64(40), 355), (60, 513), (85, 1228)])
    func aBusyServiceKeepsSettlingWorks(refused: UInt64, expectedRequests: Int) async throws {
        let before = try await simulate(refused: refused, zone: nil, expectedRequests: expectedRequests)
        let after = try await simulate(refused: refused, zone: "global", expectedRequests: expectedRequests)
        print(
            "\(refused)% refused: \(before.rate) -> \(after.rate) works/min; "
                + "\(before.longestWait) -> \(after.longestWait)")
        #expect(after.requests == before.requests)
        #expect(after.rate > before.rate * 2)
        #expect(after.longestWait <= .seconds(3))
    }

    private nonisolated static func id(_ number: Int) -> String {
        String(format: "00000000-0000-4000-8000-%012d", number)
    }

    private nonisolated static func workBody(_ number: Int, composer: Int) -> String {
        let date = number.isMultiple(of: 2) ? "" : ",\"begin\":\"1800\""
        return """
            {"id":"\(id(number))","title":"Piece Op. \(number)","relations":[
            {"type":"composer","artist":{"id":"\(id(1_000 + composer))","name":"Composer \(composer)"}\(date)}]}
            """
    }

    /// The small composers need individual lookups. The large ones need two pages each.
    @Test func aMixedLibraryUsesListsAndBatchesDates() async throws {
        let clock = SteppingClock()
        let seed = Mutex<UInt64>(42)
        let songs = (1...200).map { number in
            let composer = number <= 100 ? (number - 1) / 20 : number
            return EnrichmentTests.song(
                String(number), composer: "Composer \(composer)", work: "Piece Op. \(number)",
                workID: number <= 100 && !number.isMultiple(of: 5) ? nil : Self.id(number))
        }
        let musicFetch: Web.Fetch = { request in
            let sample = seed.withLock { value in
                value = value &* 6_364_136_223_846_793_005 &+ 1
                return (value >> 32) % 100
            }
            if sample < 60 {
                return .init(data: Data(), status: 503, retryAfter: 1, rateLimitZone: "global")
            }
            let url = try #require(request.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let artist = items.first { $0.name == "artist" }?.value
            let body: String
            if let artist {
                let composer = try #require(Int(artist.suffix(12))) - 1_000
                let offset = Int(items.first { $0.name == "offset" }?.value ?? "") ?? 0
                let base = composer * 20 + 1
                let range = offset == 0 ? base..<(base + 10) : (base + 10)..<(base + 20)
                let fillers = offset == 0 ? 90 : 10
                let other = (0..<fillers).map {
                    Self.workBody(2_000 + composer * 100 + offset + $0, composer: composer)
                }
                let entries = (range.map { Self.workBody($0, composer: composer) } + other).joined(separator: ",")
                body = """
                    {"work-count":120,"works":[\(entries)]}
                    """
            } else {
                let number = try #require(Int(url.lastPathComponent.suffix(12)))
                let composer = number <= 100 ? (number - 1) / 20 : number
                body = Self.workBody(number, composer: composer)
            }
            return .init(data: Data(body.utf8), status: 200)
        }
        let dateBatches = Mutex<[Int]>([])
        let dateFetch: Web.Fetch = { request in
            let key = Enrichment.stubKey(try #require(request.url))
            let size = key.dropFirst("sparql?".count).split(separator: ",").count
            dateBatches.withLock { $0.append(size) }
            return .init(data: Data("{\"results\":{\"bindings\":[]}}".utf8), status: 200)
        }
        let start = clock.now
        let enrichment = Enrichment(
            musicBrainz: MusicBrainz(fetch: musicFetch, pacer: clock.paced(every: 1.1)),
            wikidata: Wikidata(fetch: dateFetch, pacer: clock.paced(every: 1.1)),
            cacheURL: EnrichmentTests.cacheURL(), sleep: { clock.advance($0) }, now: { clock.date })
        await enrichment.enrich(WorkIndex(songs: songs))
        #expect(enrichment.hasAllDates)
        let batches = dateBatches.withLock { $0 }
        #expect(batches.reduce(0, +) == 100)
        #expect(batches == [50, 50])
        #expect(enrichment.musicBrainzRequests > 110)
        #expect(enrichment.musicBrainzRequests < 400)
        print("Mixed: \(enrichment.requests) requests in \(start.duration(to: clock.now)); dates \(batches)")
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
        clock.advance(.seconds(120))
        await #expect(throws: Web.Failure.http(503)) {
            try await pacer.send(
                URLRequest(url: MusicBrainz.base), isThrottle: { $0.status == 503 }, fetch: fetch)
        }
        #expect(await pacer.hold == .seconds(120))
        #expect(clock.sleeps.count == 60)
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
