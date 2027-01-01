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

    /// The priorities of the requests, in their order.
    @MainActor private final class Priorities {
        var seen: [TaskPriority] = []
    }

    /// The IDs of the works. A test changes them.
    @MainActor private final class Identities {
        var known: [String: Enrichment.Identity] = [:]
    }

    nonisolated static let composition = "Q105543609"

    struct Item: Sendable {
        var qid: String
        var ids: [String]
        /// The kinds (P31) of the item.
        var kinds = [WorkArticlesTests.composition]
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
        PersonStub(rules(items, leads: leads))
    }

    private static func rules(
        _ items: [Item], leads: [String: [String: String]]
    ) -> [(contains: String, body: String)] {
        let entities = items.map { item in
            let claims = item.ids.map { "{\"mainsnak\":{\"datavalue\":{\"value\":\"\($0)\"}}}" }.joined(separator: ",")
            let kinds = item.kinds.map { "{\"mainsnak\":{\"datavalue\":{\"value\":{\"id\":\"\($0)\"}}}}" }
                .joined(separator: ",")
            let sites = item.wiki.map { "\"\($0.key)wiki\":{\"title\":\"\($0.value)\"}" }.joined(separator: ",")
            return "\"\(item.qid)\":{\"claims\":{\"P435\":[\(claims)],\"P31\":[\(kinds)]},"
                + "\"sitelinks\":{\(sites)}}"
        }
        var rules: [(contains: String, body: String)] = [
            ("list=search", PersonStub.search(items.map(\.qid))),
            ("props=claims|sitelinks", "{\"entities\":{\(entities.joined(separator: ","))}}"),
        ]
        for (language, texts) in leads {
            let pages = texts.enumerated().map { offset, text in
                let qid = items.first { $0.wiki[language] == text.key }?.qid ?? ""
                return "\"\(offset)\":{\"title\":\"\(text.key)\",\"extract\":\"\(text.value)\","
                    + "\"pageprops\":{\"wikibase_item\":\"\(qid)\"}}"
            }
            let body = "{\"query\":{\"pages\":{\(pages.joined(separator: ","))}}}"
            rules.append(("\(language).wikipedia.org/w/api.php", body))
        }
        return rules
    }

    private static func cacheURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "work-articles-\(UUID().uuidString)/articles.json")
    }

    private func makeArticles(
        _ stub: PersonStub, languages: TextLanguages = TextLanguages(app: .english, fallback: nil),
        cacheURL: URL = WorkArticlesTests.cacheURL(), connection: Connection? = nil, identities: Identities? = nil,
        now: Date = .now,
        sleep: @escaping @Sendable (Duration) async -> Void = { _ in }
    ) -> WorkArticles {
        var service = stub.service
        service.textLanguages = { languages }
        return makeArticles(
            service: service, cacheURL: cacheURL, connection: connection, identities: identities, now: now,
            sleep: sleep)
    }

    private func makeArticles(
        service: PersonFactsService, cacheURL: URL = WorkArticlesTests.cacheURL(), connection: Connection? = nil,
        identities: Identities? = nil, now: Date = .now,
        sleep: @escaping @Sendable (Duration) async -> Void = { _ in }
    ) -> WorkArticles {
        WorkArticles(
            service: service, cacheURL: cacheURL,
            identity: { work in
                guard let id = WorkKind.musicBrainz.value(in: work.id) else { return .withoutID }
                return identities?.known[work.title] ?? .certain(id)
            },
            reach: { connection?.reach ?? .library }, now: { now }, sleep: sleep, jitter: { 0 })
    }

    private static let fifth = Item(qid: "Q188709", ids: [id(0)], wiki: ["en": "Symphony No. 5"])
    private static let english = ["en": ["Symphony No. 5": "The Fifth is a symphony."]]

    // MARK: Match

    @Test func theIDLeadsToTheArticle() async throws {
        let stub = Self.stub([Self.fifth], leads: Self.english)
        let articles = makeArticles(stub)
        let work = try #require(Self.library(1).first)
        #expect(articles.about(work) == .loading)
        await articles.finish()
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
        // A film, a work mixed with a film, an album, a disambiguation page, a poem, and an item without a kind.
        [Item(qid: "Q1", ids: [id(0)], kinds: ["Q11424"], wiki: ["en": "One"])],
        [Item(qid: "Q1", ids: [id(0)], kinds: [composition, "Q11424"], wiki: ["en": "One"])],
        [Item(qid: "Q1", ids: [id(0)], kinds: ["Q482994"], wiki: ["en": "One"])],
        [Item(qid: "Q1", ids: [id(0)], kinds: ["Q4167410"], wiki: ["en": "One"])],
        [Item(qid: "Q1", ids: [id(0)], kinds: ["Q7725634"], wiki: ["en": "One"])],
        [Item(qid: "Q1", ids: [id(0)], kinds: [], wiki: ["en": "One"])],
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

    /// The kinds that Wikidata gives to the St Matthew Passion, The Magic Flute, Petrushka, The Nutcracker, the
    /// Brandenburg Concertos, Es ist ein Ros entsprungen, and Boléro.
    @Test(arguments: [
        ["Q781815"], ["Q58483083"], ["Q15079786"], ["Q58483088"], ["Q115473170", Self.composition], ["Q856713"],
        ["Q15079786", Self.composition, "Q17537576"],
    ])
    func aMusicalWorkOfAnyKindGivesItsArticle(kinds: [String]) async throws {
        let item = Item(qid: "Q1", ids: [Self.id(0)], kinds: kinds, wiki: ["en": "One"])
        let stub = Self.stub([item], leads: ["en": ["One": "A work."]])
        let found = try await Self.lookUp(stub)
        #expect(found[Self.id(0)]?.text == "A work.")
    }

    private static func lookUp(
        _ stub: PersonStub, _ ids: [String] = [WorkArticlesTests.id(0)]
    ) async throws -> [String: WikipediaArticle] {
        try await stub.service.workArticles(musicBrainzIDs: ids, in: TextLanguages(app: .english, fallback: nil))
    }

    /// A link that the lookup found by title is a guess. The listener can make it certain.
    @Test func onlyATagOrTheListenerNamesTheWork() async {
        let stub = MusicBrainzStub()
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
        let summer = EnrichmentTests.work("Summer")
        // The tag can name a movement, and only MusicBrainz knows its whole work.
        #expect(enrichment.cache.identity(of: summer) == .pending)
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.cache.identity(of: summer) == .certain(MusicBrainzStub.summer))
        let etude = EnrichmentTests.work("Étude in C major, Op. 10 No. 1")
        #expect(enrichment.link(of: etude) == .found(MusicBrainzStub.etude))
        #expect(enrichment.cache.identity(of: etude) == .withoutID)
        await enrichment.confirm(WorkCandidate(id: MusicBrainzStub.etude, title: "Étude", score: 100), for: etude)
        #expect(enrichment.cache.identity(of: etude) == .certain(MusicBrainzStub.etude))
    }

    /// More items than one answer holds can name an ID a second time.
    @Test func aPartOfTheHitsNamesNoWorkForSure() async throws {
        let part =
            "{\"continue\":{\"sroffset\":50,\"continue\":\"-||\"},"
            + "\"query\":{\"search\":[{\"title\":\"Q188709\"}]}}"
        let whole = Self.stub([Self.fifth], leads: Self.english)
        let both = "P435=\(Self.id(0))|P435=\(Self.id(1))"
        // Each ID alone has a whole answer.
        let split = PersonStub([(contains: both, body: part)] + Self.rules([Self.fifth], leads: Self.english))
        let found = try await Self.lookUp(split, [Self.id(0), Self.id(1)])
        let expected = try await Self.lookUp(whole)
        #expect(!expected.isEmpty)
        #expect(found == expected)
        let ambiguous = PersonStub([("list=search", part)])
        let none = try await Self.lookUp(ambiguous)
        #expect(none.isEmpty)
        #expect(ambiguous.requests.count == 1)
    }

    nonisolated private static let finalPages: [([String: String], String?)] = [
        (["wikibase_item": "Q1"], "The lead."), (["wikibase_item": "Q2"], nil),
        (["wikibase_item": "Q1", "disambiguation": ""], nil), ([:], nil),
    ]

    /// Wikipedia answers a redirect with the page behind it. Only that page says which item it is about.
    @Test(arguments: Self.finalPages)
    func thePageMustNameTheItem(props: [String: String], lead: String?) async throws {
        let item = Item(qid: "Q1", ids: [Self.id(0)], wiki: ["en": "Old"])
        let pageprops = String(decoding: try JSONEncoder().encode(props), as: UTF8.self)
        let page = "{\"title\":\"New\",\"extract\":\"The lead.\",\"pageprops\":\(pageprops)}"
        let pages = "{\"query\":{\"pages\":{\"1\":\(page)}}}"
        let stub = PersonStub(Self.rules([item], leads: [:]) + [(contains: "prop=extracts", body: pages)])
        let found = try await Self.lookUp(stub)
        #expect(found[Self.id(0)]?.text == lead)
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
        await second.finish()
        #expect(second.entries[Self.id(0)]?.article?.text == "The Fifth is a symphony.")
        second.start([work])
        #expect(second.entries[Self.id(0)]?.article?.text == "The Fifth is a symphony.")
        await second.finish()
        #expect(second.entries[Self.id(0)]?.article?.text == "Die Fünfte.")
    }

    /// The listener changes the fallback language during a round. The answer belongs to the languages before.
    @Test func aChangeOfLanguageDuringARoundAsksAgain() async throws {
        let item = Item(qid: "Q188709", ids: [Self.id(0)], wiki: ["en": "Symphony No. 5"])
        let stub = Self.stub([item], leads: Self.english)
        let languages = PersonTextLanguageTests.Languages(TextLanguages(app: .german, fallback: nil))
        var service = stub.service
        let fetch = service.fetch
        service.textLanguages = { languages.value }
        service.fetch = { request in
            let answer = try await fetch(request)
            languages.value = PersonTextLanguageTests.german
            return answer
        }
        let articles = makeArticles(service: service)
        articles.start(Self.library(1))
        await articles.finish()
        #expect(articles.entries[Self.id(0)]?.textKey == "de>en")
        #expect(articles.entries[Self.id(0)]?.article?.text == "The Fifth is a symphony.")
        #expect(stub.requests.count { $0.contains("list=search") } == 2)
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

    /// Low Data Mode and a metered connection carry opened works only, and Stay Offline nothing.
    @Test func theConnectionSaysWhatThePassMayAsk() throws {
        let connection = ServerConnection(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        #expect(WorkArticles.Reach(connection) == .library)
        connection.networkChanged(to: .init(constrained: true))
        #expect(WorkArticles.Reach(connection) == .openedWorks)
        connection.networkChanged(to: .cellular)
        #expect(WorkArticles.Reach(connection) == .openedWorks)
        connection.networkChanged(to: .none)
        #expect(connection.displayedOffline == .online)
        #expect(WorkArticles.Reach(connection) == .nothing)
        connection.networkChanged(to: .wifi)
        connection.report(URLError(.timedOut))
        #expect(connection.immediateOffline == .offline(.serverDoesNotAnswer))
        #expect(WorkArticles.Reach(connection) == .library)
        connection.staysOffline = true
        #expect(WorkArticles.Reach(connection) == .nothing)
    }

    /// Stay Offline ends a round between two requests. That is no failure, so no wait follows.
    @Test func aRoundStopsWhenTheConnectionChanges() async throws {
        let connection = Connection()
        let stub = Self.stub([Self.fifth], leads: Self.english)
        var service = stub.service
        let fetch = service.fetch
        service.fetch = { request in
            let answer = try await fetch(request)
            await MainActor.run { connection.reach = .nothing }
            return answer
        }
        let articles = makeArticles(service: service, connection: connection)
        let work = try #require(Self.library(1).first)
        articles.start([work])
        await articles.finish()
        #expect(stub.requests.count == 1)
        #expect(articles.retry == nil)
        #expect(articles.about(work) == .pending)
    }

    @Test func theOpenWorkResumesAfterBackgroundExpiry() async throws {
        let connection = Connection()
        connection.reach = .nothing
        let stub = Self.stub([Self.fifth], leads: Self.english)
        let articles = makeArticles(stub, connection: connection)
        let works = Self.library(2)
        let work = try #require(works.first)
        let other = try #require(works.last)
        articles.start(works)
        articles.pageOpened(other)
        articles.pageClosed(other)
        articles.pageOpened(work)
        await articles.finish()
        #expect(articles.about(work) == .pending)
        articles.expireBackgroundPass()
        connection.reach = .library
        articles.resumeAfterBackgroundExpiry()
        await articles.finish()
        #expect(articles.entries[Self.id(0)]?.article?.text == "The Fifth is a symphony.")
        #expect(articles.about(other) == .withoutArticle)
        #expect(stub.requests.count { $0.contains("list=search") } == 1)
    }

    /// Nothing starts a round before the return. Then the visible work goes first, and the others follow.
    @Test func theArticlePassResumesAfterBackgroundExpiry() async throws {
        let connection = Connection()
        connection.reach = .nothing
        let stub = Self.stub([])
        let articles = makeArticles(stub, connection: connection)
        let works = Self.library(45)
        articles.start(works)
        articles.pageOpened(try #require(works.last))
        await articles.finish()
        articles.expireBackgroundPass()
        connection.reach = .library
        articles.identitiesChanged()
        await articles.finish()
        #expect(stub.requests.isEmpty)
        articles.resumeAfterBackgroundExpiry()
        await articles.finish()
        #expect(stub.requests.first?.contains(Self.id(44)) == true)
        #expect(articles.entries.count == 45)
    }

    @Test func theArticlePassResumesWithoutAnOpenWork() async throws {
        let connection = Connection()
        connection.reach = .nothing
        let articles = makeArticles(Self.stub([]), connection: connection)
        articles.start(Self.library(3))
        await articles.finish()
        articles.expireBackgroundPass()
        connection.reach = .library
        articles.resumeAfterBackgroundExpiry()
        await articles.finish()
        #expect(articles.entries.count == 3)
    }

    @Test func aReturnWithoutExpiryStartsNoArticlePass() async throws {
        let connection = Connection()
        connection.reach = .nothing
        let stub = Self.stub([])
        let articles = makeArticles(stub, connection: connection)
        let works = Self.library(2)
        articles.start(works)
        articles.pageOpened(try #require(works.first))
        await articles.finish()
        connection.reach = .library
        articles.resumeAfterBackgroundExpiry()
        await articles.finish()
        #expect(stub.requests.isEmpty)
    }

    // MARK: IDs

    /// MusicBrainz names the whole work of a movement after the page opened.
    @Test func anOpenedWorkGetsItsArticleWhenItsIDArrives() async throws {
        let identities = Identities()
        identities.known["Work 0"] = .pending
        let stub = Self.stub([Self.fifth], leads: Self.english)
        let held = HeldSleep()
        let articles = makeArticles(stub, identities: identities, sleep: { await held.sleep($0) })
        let work = try #require(Self.library(1).first)
        articles.start([work])
        articles.prefer(work)
        await articles.finish()
        #expect(articles.about(work) == .pending)
        #expect(stub.requests.isEmpty)
        identities.known["Work 0"] = .certain(Self.id(0))
        articles.identitiesChanged()
        await articles.finish()
        #expect(articles.entries[Self.id(0)]?.article?.text == "The Fifth is a symphony.")
        articles.stop()
        held.end()
    }

    /// The IDs of many works arrive one by one. One round asks about all of them.
    @Test func newIDsGoOutTogether() async throws {
        let identities = Identities()
        let works = Self.library(5)
        for work in works { identities.known[work.title] = .pending }
        let stub = Self.stub([])
        let held = HeldSleep()
        let articles = makeArticles(stub, identities: identities, sleep: { await held.sleep($0) })
        articles.start(works)
        // The first read of the library must see the works without their IDs.
        await articles.finish()
        for work in works {
            identities.known[work.title] = nil
            articles.identitiesChanged()
        }
        await articles.finish()
        #expect(stub.requests.isEmpty)
        #expect(await held.next() == 60)
        held.end()
        while articles.entries.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(articles.entries.count == 5)
        #expect(stub.requests.count == 1)
    }

    /// The article of a movement must not show once the whole work is known.
    @Test func anotherIDHidesTheOldArticle() async throws {
        let identities = Identities()
        let articles = makeArticles(Self.stub([Self.fifth], leads: Self.english), identities: identities)
        let work = try #require(Self.library(1).first)
        articles.start([work])
        await articles.finish()
        #expect(articles.entries[Self.id(0)]?.article != nil)
        identities.known["Work 0"] = .certain(Self.id(7))
        #expect(articles.about(work) == .pending)
        articles.start([work])
        await articles.finish()
        #expect(articles.about(work) == .withoutArticle)
    }

    /// The file holds the works of the library only. A work without a known ID can still own an article.
    @Test func articlesOfRemovedWorksGo() async throws {
        let identities = Identities()
        let works = Self.library(3)
        let articles = makeArticles(Self.stub([]), identities: identities)
        articles.start(works)
        await articles.finish()
        #expect(articles.entries.count == 3)
        identities.known["Work 0"] = .pending
        articles.start(Array(works.prefix(2)))
        await articles.finish()
        #expect(articles.entries.count == 3)
        identities.known["Work 0"] = nil
        articles.start(Array(works.prefix(2)))
        await articles.finish()
        #expect(Set(articles.entries.keys) == [Self.id(0), Self.id(1)])
    }

    @Test func theCacheStaysOutOfTheBackup() throws {
        let url = Self.cacheURL()
        _ = makeArticles(Self.stub([]), cacheURL: url)
        let values = try url.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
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

    /// Opened works must not shorten the wait after a failure.
    @Test func anOpenedWorkKeepsTheWaitAfterAFailure() async throws {
        let stub = Self.stub([Self.fifth], leads: Self.english)
        let held = HeldSleep()
        let articles = makeArticles(stub, sleep: { await held.sleep($0) })
        let works = Self.library(4)
        stub.fail(["list=search"])
        articles.start([works[0]])
        await articles.finish()
        let retry = try #require(articles.retry)
        #expect(await held.next() == 60)
        for work in works {
            articles.prefer(work)
            articles.start(works)
            await articles.finish()
        }
        #expect(stub.requests.count == 1)
        stub.fail([])
        held.end()
        await retry.value
        await articles.finish()
        #expect(articles.entries.count == 4)
    }

    /// On a metered connection nothing else asks for an opened work, so it must stay in the work list after any
    /// number of failures.
    @Test func anOpenedWorkStaysOpenAfterManyFailuresOnAMeteredConnection() async throws {
        let connection = Connection()
        connection.reach = .openedWorks
        let stub = Self.stub([Self.fifth], leads: Self.english)
        let held = HeldSleep()
        let articles = makeArticles(stub, connection: connection, sleep: { await held.sleep($0) })
        let work = try #require(Self.library(1).first)
        stub.fail(["list=search"])
        articles.prefer(work)
        await articles.finish()
        let first = try #require(articles.retry)
        #expect(await held.next() == 60)
        held.end()
        await first.value
        await articles.finish()
        let second = try #require(articles.retry)
        #expect(await held.next() == 120)
        #expect(articles.about(work) == .pending)
        stub.fail([])
        held.end()
        await second.value
        await articles.finish()
        #expect(articles.entries[Self.id(0)]?.article?.text == "The Fifth is a symphony.")
    }

    /// The listener looks at the page of an opened work. A busy device holds back requests of a low priority.
    @Test func anOpenedWorkDoesNotWaitAtALowPriority() async throws {
        let priorities = Priorities()
        var service = Self.stub([Self.fifth], leads: Self.english).service
        service.textLanguages = { TextLanguages(app: .english, fallback: nil) }
        let fetch = service.fetch
        service.fetch = { request in
            // The base priority, because the wait of this test raises the current one.
            let priority = Task.basePriority ?? .background
            await MainActor.run { priorities.seen.append(priority) }
            return try await fetch(request)
        }
        let articles = makeArticles(service: service)
        articles.prefer(try #require(Self.library(1).first))
        await articles.finish()
        let high = TaskPriority.userInitiated
        #expect(priorities.seen == [high, high, high])
    }

    /// An error of the Action API comes with status 200.
    @Test func anAnswerOfAnotherShapeIsNoAnswer() async {
        let stub = PersonStub([("list=search", "{\"error\":{\"code\":\"internal\"}}")])
        await #expect(throws: URLError.self) { try await Self.lookUp(stub) }
    }

    /// An item that the answer leaves out could name the ID too.
    @Test func anAnswerWithoutEveryItemIsNoAnswer() async {
        let entity = PersonStub.entity("Q1", label: "One", description: nil)
        let stub = PersonStub([("list=search", PersonStub.search(["Q1", "Q2"])), ("props=claims|sitelinks", entity)])
        await #expect(throws: URLError.self) { try await Self.lookUp(stub) }
    }
}
