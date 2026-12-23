import Foundation
import Testing

@testable import Klassik

struct PersonBestKnownTests {
    @Test @MainActor func cachesMeasuresAndQueuesOldFactsWithoutLosingChoices() async throws {
        var cache = PersonFactsStore.Cache()
        cache.version = 2
        cache.composers = ["Composer": .person("Q1")]
        cache.performers = ["Performer": .person("Q1")]
        cache.chosen = ["Composer"]
        cache.people = ["Q1": PersonFacts(qid: "Q1", name: "Person")]
        cache.checked = ["composer:Composer": .now, "performer:Performer": .now]
        cache.due = ["composer:Composer": .distantFuture, "performer:Performer": .distantFuture]
        let migrated = try JSONDecoder().decode(PersonFactsStore.Cache.self, from: JSONEncoder().encode(cache))
        #expect(migrated.checked == cache.checked)
        #expect(migrated.due == ["composer:Composer": .distantPast, "performer:Performer": .distantPast])
        #expect(migrated.chosen == ["Composer"])
        #expect(migrated.people["Q1"]?.name == "Person")
        cache.version = PersonFactsStore.Cache.version
        cache.people["Q1"]?.sitelinkCount = 3
        cache.people["Q1"]?.pageViews = 120
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONEncoder().encode(cache).write(to: url)
        let requests = Requests()
        let service = PersonFactsService(
            respond: { request in
                await requests.record(try #require(request.url))
                throw URLError(.notConnectedToInternet)
            }, pacer: WikimediaPacer(interval: .zero))
        let store = PersonFactsStore(service: service, cacheURL: url)
        #expect(store.facts(of: .composer("Composer"))?.pageViews == 120)
        #expect(store.facts(of: .performer("Performer"))?.sitelinkCount == 3)
        #expect(store.cache.checked == cache.checked)
        #expect(await requests.urls.isEmpty)
    }

    actor Requests {
        var urls: [URL] = []
        var waits: [Duration] = []

        func record(_ url: URL) { urls.append(url) }
        func slept(_ duration: Duration) { waits.append(duration) }
    }

    static let entity = """
        {"entities":{"Q1":{"labels":{"en":{"value":"Person"}},"claims":{},
        "sitelinks":{"enwiki":{"title":"Person / one"},"dewiki":{"title":"Person"},
        "frwiki":{"title":"Personne"}}}}}
        """

    @Test func fetchesEnglishViewsForTheLastCompleteMonthThroughTheSharedPacer() async throws {
        let requests = Requests()
        let pacer = WikimediaPacer(interval: .milliseconds(300), sleep: { await requests.slept($0) })
        var service = PersonFactsService(
            respond: { request in
                let url = try #require(request.url)
                await requests.record(url)
                #expect(request.value(forHTTPHeaderField: "User-Agent") == PersonFactsService.userAgent)
                if url.host() == "www.wikidata.org" {
                    #expect(!url.absoluteString.contains("sitefilter"))
                    return .init(data: Data(Self.entity.utf8), status: 200)
                }
                if url.host() == "wikimedia.org" {
                    return .init(data: Data("{\"items\":[{\"views\":120}]}".utf8), status: 200)
                }
                return .init(data: Data(), status: 404)
            }, pacer: pacer)
        service.now = { Date(timeIntervalSince1970: 1_738_368_000) }
        let facts = try #require(try await service.facts(qid: "Q1"))
        #expect(facts.sitelinkCount == 3)
        #expect(facts.pageViews == 120)
        let urls = await requests.urls
        let views = try #require(urls.first { $0.host() == "wikimedia.org" })
        #expect(
            views.absoluteString.contains(
                "en.wikipedia.org/all-access/user/Person_%2F_one/monthly/2025010100/2025013100"))
        #expect(await requests.waits.count == urls.count - 1)
        let restored = try JSONDecoder().decode(PersonFacts.self, from: JSONEncoder().encode(facts))
        #expect(restored.sitelinkCount == 3)
        #expect(restored.pageViews == 120)
    }

    @Test func failedViewsLeaveFactsAvailableAndSuccessfulZeroViewsStayZero() async throws {
        for status in [200, 404, 503] {
            let service = PersonFactsService(
                respond: { request in
                    if request.url?.host() == "www.wikidata.org" {
                        return .init(data: Data(Self.entity.utf8), status: 200)
                    }
                    if request.url?.host() == "wikimedia.org" {
                        return .init(data: Data("{\"items\":[{\"views\":0}]}".utf8), status: status)
                    }
                    return .init(data: Data(), status: 404)
                }, pacer: WikimediaPacer(interval: .zero))
            let facts = try #require(try await service.facts(qid: "Q1"))
            #expect(facts.name == "Person")
            #expect(facts.pageViews == (status == 200 ? 0 : nil))
            // A 404 is an answer: the article has no views. A 503 is no answer, so the pass asks again soon.
            #expect(facts.pageViewsUnread == (status == 503 ? true : nil))
        }
    }
}
