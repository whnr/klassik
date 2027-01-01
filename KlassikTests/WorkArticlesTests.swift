import Foundation
import Testing

@testable import Klassik

/// The Wikipedia lead of a work, found by its MusicBrainz ID alone.
@Suite(.timeLimit(.minutes(1)))
@MainActor
struct WorkArticlesTests {
    /// The connection of a run. A test changes it.
    @MainActor private final class Connection {
        var reach = WorkArticles.Reach.library
    }

    struct Item: Sendable {
        var qid: String
        var ids: [String]
        /// The article titles by language.
        var wiki: [String: String] = [:]
    }

    nonisolated static func id(_ number: Int) -> String {
        "00000000-0000-4000-8000-" + String(format: "%012ld", number)
    }

    private static func library(_ count: Int) -> [WorkIndex.Work] {
        let songs = (0..<count).map {
            EnrichmentTests.song("\($0)", composer: "Frédéric Chopin", work: "Work \($0)", workID: id($0))
        }
        let works = WorkIndex(songs: songs).composers.flatMap(\.works)
        return (0..<count).compactMap { number in works.first { $0.title == "Work \(number)" } }
    }

    /// Answers every search with all items, as the service filters them by their IDs.
    private static func stub(_ items: [Item], leads: [String: [String: String]] = [:]) -> PersonStub {
        let entities = items.map { item in
            let claims = item.ids.map { "{\"mainsnak\":{\"datavalue\":{\"value\":\"\($0)\"}}}" }.joined(separator: ",")
            let sites = item.wiki.map { "\"\($0.key)wiki\":{\"title\":\"\($0.value)\"}" }.joined(separator: ",")
            return "\"\(item.qid)\":{\"claims\":{\"P435\":[\(claims)]},\"sitelinks\":{\(sites)}}"
        }
        var rules: [(contains: String, body: String)] = [
            ("list=search", PersonStub.search(items.map(\.qid))),
            ("props=claims|sitelinks", "{\"entities\":{\(entities.joined(separator: ","))}}"),
        ]
        for (language, texts) in leads {
            let pages = texts.enumerated().map {
                "\"\($0.offset)\":{\"title\":\"\($0.element.key)\",\"extract\":\"\($0.element.value)\"}"
            }
            let body = "{\"query\":{\"pages\":{\(pages.joined(separator: ","))}}}"
            rules.append(("\(language).wikipedia.org/w/api.php", body))
        }
        return PersonStub(rules)
    }

    private static func cacheURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "work-articles-\(UUID().uuidString).json")
    }

    private func makeArticles(
        _ stub: PersonStub, languages: TextLanguages = TextLanguages(app: .english, fallback: nil),
        cacheURL: URL = WorkArticlesTests.cacheURL(), connection: Connection? = nil, now: Date = .now,
        sleep: @escaping @Sendable (Duration) async -> Void = { _ in }
    ) -> WorkArticles {
        var service = stub.service
        service.textLanguages = { languages }
        return WorkArticles(
            service: service, cacheURL: cacheURL,
            ids: { WorkKind.musicBrainz.value(in: $0.id).map { [$0] } ?? [] },
            reach: { connection?.reach ?? .library }, now: { now }, sleep: sleep, jitter: { 0 })
    }

    private static let fifth = Item(qid: "Q188709", ids: [id(0)], wiki: ["en": "Symphony No. 5"])
    private static let english = ["en": ["Symphony No. 5": "The Fifth is a symphony."]]

    // MARK: Match

    @Test func theIDLeadsToTheArticle() async throws {
        let stub = Self.stub([Self.fifth], leads: Self.english)
        let articles = makeArticles(stub)
        let work = try #require(Self.library(1).first)
        #expect(articles.about(work) == .pending)
        articles.start([work])
        await articles.finish()
        let url = URL(string: "https://en.wikipedia.org/wiki/Symphony_No._5")
        #expect(
            articles.about(work)
                == .article(WikipediaArticle(text: "The Fifth is a symphony.", url: url), musicBrainzID: Self.id(0)))
        #expect(stub.requests.count == 3)
        #expect(stub.requests.first?.contains("srsearch=haswbstatement:P435=\(Self.id(0))&") == true)
        #expect(!stub.requests.contains { $0.contains("Work 0") })
    }

    nonisolated private static let uncertain: [[Item]] = [
        [],
        // The item has no article.
        [Item(qid: "Q1", ids: [id(0)])],
        // The ID names two items.
        [Item(qid: "Q1", ids: [id(0)], wiki: ["en": "One"]), Item(qid: "Q2", ids: [id(0)], wiki: ["en": "Two"])],
        // The item stands for another work.
        [Item(qid: "Q1", ids: [id(7)], wiki: ["en": "One"])],
    ]

    @Test(arguments: Self.uncertain)
    func withoutACertainMatchThereIsNoArticle(items: [Item]) async throws {
        let stub = Self.stub(items, leads: ["en": ["One": "One.", "Two": "Two."]])
        let articles = makeArticles(stub)
        let work = try #require(Self.library(1).first)
        articles.start([work])
        await articles.finish()
        #expect(articles.about(work) == .withoutArticle)
        #expect(stub.requests.count { $0.contains("list=search") } == 1)
    }

    @Test func aWorkWithoutAnIDSendsNothing() async {
        let stub = Self.stub([Self.fifth], leads: Self.english)
        let articles = makeArticles(stub)
        let work = EnrichmentTests.work("Étude in C major, Op. 10 No. 1")
        articles.start([work])
        articles.prefer(work)
        await articles.finish()
        #expect(articles.about(work) == .withoutID)
        #expect(stub.requests.isEmpty)
    }

    /// A link that the lookup found by title is a guess. The listener can make it certain.
    @Test func onlyATagOrTheListenerNamesTheWork() async {
        let stub = MusicBrainzStub()
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
        let summer = EnrichmentTests.work("Summer")
        #expect(enrichment.certainMusicBrainzIDs(of: summer) == [MusicBrainzStub.summerFirstMovement])
        await enrichment.enrich(EnrichmentTests.index)
        // MusicBrainz names the whole work of the tagged movement.
        #expect(
            enrichment.certainMusicBrainzIDs(of: summer)
                == [MusicBrainzStub.summer, MusicBrainzStub.summerFirstMovement])
        let etude = EnrichmentTests.work("Étude in C major, Op. 10 No. 1")
        #expect(enrichment.link(of: etude) == .found(MusicBrainzStub.etude))
        #expect(enrichment.certainMusicBrainzIDs(of: etude).isEmpty)
        await enrichment.confirm(WorkCandidate(id: MusicBrainzStub.etude, title: "Étude", score: 100), for: etude)
        #expect(enrichment.certainMusicBrainzIDs(of: etude) == [MusicBrainzStub.etude])
    }

    /// Wikipedia answers a moved article under its new title.
    @Test func aMovedArticleStillBelongsToItsWork() async throws {
        let stub = PersonStub([
            ("list=search", PersonStub.search(["Q1"])),
            (
                "props=claims|sitelinks",
                "{\"entities\":{\"Q1\":{\"claims\":{\"P435\":[{\"mainsnak\":{\"datavalue\":{\"value\":"
                    + "\"\(Self.id(0))\"}}}]},\"sitelinks\":{\"enwiki\":{\"title\":\"Old\"}}}}}"
            ),
            (
                "prop=extracts",
                "{\"query\":{\"redirects\":[{\"from\":\"Old\",\"to\":\"New\"}],"
                    + "\"pages\":{\"1\":{\"title\":\"New\",\"extract\":\"The lead.\"}}}}"
            ),
        ])
        let found = try await stub.service.workArticles(musicBrainzIDs: [Self.id(0)])
        #expect(found[Self.id(0)]?.text == "The lead.")
    }

    // MARK: Language

    @Test func theFallbackGivesTheArticleThatTheAppLanguageLacks() async throws {
        let items = [
            Item(qid: "Q1", ids: [Self.id(0)], wiki: ["de": "Eins", "en": "One"]),
            Item(qid: "Q2", ids: [Self.id(1)], wiki: ["en": "Two"]),
        ]
        let stub = Self.stub(items, leads: ["de": ["Eins": "Ein Werk."], "en": ["One": "A work.", "Two": "Another."]])
        let articles = makeArticles(stub, languages: PersonTextLanguageTests.german)
        articles.start(Self.library(2))
        await articles.finish()
        #expect(articles.entries[Self.id(0)]?.article?.text == "Ein Werk.")
        #expect(articles.entries[Self.id(0)]?.article?.url?.host() == "de.wikipedia.org")
        #expect(articles.entries[Self.id(1)]?.article?.text == "Another.")
        #expect(articles.entries[Self.id(1)]?.article?.url?.host() == "en.wikipedia.org")
        #expect(stub.requests.contains { $0.contains("sitefilter=dewiki|enwiki") })
        // The English request asks only for the work without a German article.
        #expect(stub.requests.contains { $0.contains("en.wikipedia.org") && $0.contains("titles=Two&") })
    }

    @Test func anotherLanguageAsksAgainAndKeepsTheOldTextUntilThen() async throws {
        let url = Self.cacheURL()
        let work = try #require(Self.library(1).first)
        let first = makeArticles(Self.stub([Self.fifth], leads: Self.english), cacheURL: url)
        first.start([work])
        await first.finish()
        await first.saved()

        let item = Item(qid: "Q188709", ids: [Self.id(0)], wiki: ["en": "Symphony No. 5", "de": "5. Sinfonie"])
        let stub = Self.stub([item], leads: ["de": ["5. Sinfonie": "Die Fünfte."]])
        let second = makeArticles(stub, languages: PersonTextLanguageTests.german, cacheURL: url)
        #expect(second.entries[Self.id(0)]?.article?.text == "The Fifth is a symphony.")
        second.start([work])
        #expect(second.entries[Self.id(0)]?.article?.text == "The Fifth is a symphony.")
        await second.finish()
        #expect(second.entries[Self.id(0)]?.article?.text == "Die Fünfte.")
    }

    // MARK: Storage

    @Test func aStoredArticleShowsOfflineAndSendsNothing() async throws {
        let url = Self.cacheURL()
        let work = try #require(Self.library(1).first)
        let online = makeArticles(Self.stub([Self.fifth], leads: Self.english), cacheURL: url)
        online.start([work])
        await online.finish()
        await online.saved()

        let connection = Connection()
        connection.reach = .nothing
        let stub = PersonStub([])
        let offline = makeArticles(stub, cacheURL: url, connection: connection)
        offline.start([work])
        offline.prefer(work)
        await offline.finish()
        #expect(offline.about(work) == online.about(work))
        #expect(stub.requests.isEmpty)
    }

    /// An article is due after a year, a work without one after 90 days.
    @Test(arguments: [(364, 0), (366, 3)])
    func aStoredArticleIsAskedForAgainWhenItIsDue(days: Int, requests: Int) async throws {
        let url = Self.cacheURL()
        let works = Self.library(1)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let first = makeArticles(Self.stub([Self.fifth], leads: Self.english), cacheURL: url, now: start)
        first.start(works)
        await first.finish()
        await first.saved()
        let stub = Self.stub([Self.fifth], leads: Self.english)
        let later = makeArticles(stub, cacheURL: url, now: start.addingTimeInterval(Double(days) * 86_400))
        later.start(works)
        await later.finish()
        #expect(stub.requests.count == requests)
    }

    // MARK: Order

    @Test func anOpenedWorkGoesFirst() async throws {
        let works = Self.library(45)
        let stub = Self.stub([])
        let connection = Connection()
        connection.reach = .nothing
        let articles = makeArticles(stub, connection: connection)
        articles.start(works)
        articles.prefer(try #require(works.last))
        await articles.finish()
        #expect(stub.requests.isEmpty)
        connection.reach = .library
        articles.start(works)
        await articles.finish()
        // Three rounds of at most 20 works. The opened work is in the first one, before its turn.
        #expect(stub.requests.count == 3)
        #expect(stub.requests.first?.contains(Self.id(44)) == true)
        #expect(stub.requests.first?.contains(Self.id(18)) == true)
        #expect(stub.requests.first?.contains(Self.id(19)) == false)
        #expect(articles.entries.count == 45)
    }

    @Test func aMeteredConnectionCarriesOpenedWorksOnly() async throws {
        let works = Self.library(3)
        let connection = Connection()
        connection.reach = .openedWorks
        let articles = makeArticles(Self.stub([]), connection: connection)
        articles.start(works)
        articles.prefer(works[1])
        await articles.finish()
        #expect(Array(articles.entries.keys) == [Self.id(1)])
    }

    // MARK: Failure

    /// No answer is not "no article": the work stays open, and the pass asks again by itself.
    @Test func aFailedRequestIsTriedAgain() async throws {
        let stub = Self.stub([Self.fifth], leads: Self.english)
        let held = HeldSleep()
        let articles = makeArticles(stub, sleep: { await held.sleep($0) })
        let work = try #require(Self.library(1).first)
        stub.fail(["en.wikipedia.org"])
        articles.start([work])
        await articles.finish()
        #expect(articles.about(work) == .pending)
        let retry = try #require(articles.retry)
        #expect(await held.next() == 60)
        stub.fail([])
        held.end()
        await retry.value
        await articles.finish()
        #expect(articles.entries[Self.id(0)]?.article?.text == "The Fifth is a symphony.")
    }

    /// An error of the Action API comes with status 200.
    @Test func anAnswerOfAnotherShapeIsNoAnswer() async {
        let stub = PersonStub([("list=search", "{\"error\":{\"code\":\"internal\"}}")])
        await #expect(throws: URLError.self) {
            try await stub.service.workArticles(musicBrainzIDs: [Self.id(0)])
        }
    }
}
