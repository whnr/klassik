import Foundation
import Observation

/// The lead of the Wikipedia article of a work.
struct WikipediaArticle: Codable, Equatable, Sendable {
    var text: String
    var url: URL?
}

/// The Wikipedia articles of the works, loaded in the background and kept on the device. The match is strict: a
/// MusicBrainz work ID names one Wikidata item (P435), and that item links the article. Nothing searches by title.
@MainActor @Observable
final class WorkArticles {
    /// What the About tab of a work shows.
    enum About: Equatable {
        /// No tag and no listener gave the work a MusicBrainz ID.
        case withoutID
        case pending
        case withoutArticle
        case article(WikipediaArticle, musicBrainzID: String)
    }

    /// What the connection lets the pass ask for.
    enum Reach {
        case nothing
        /// A metered connection carries the works that the listener opens, as it carries the facts of a person page.
        case openedWorks
        case library
    }

    /// The answer for one MusicBrainz work ID. Without an article, Wikipedia has none.
    struct Entry: Codable, Equatable, Sendable {
        var article: WikipediaArticle?
        /// The languages (`TextLanguages.key`) that the lookup asked for.
        var textKey: String
        /// When the pass asks again.
        var due: Date
    }

    private(set) var entries: [String: Entry] = [:]

    private let service: PersonFactsService
    private let file: JSONFileWriter
    private let ids: @MainActor (WorkIndex.Work) -> [String]
    private let reach: @MainActor () -> Reach
    private let now: () -> Date
    private let sleep: @Sendable (Duration) async -> Void
    private let jitter: () -> Double
    /// The open IDs of the library, in the order of their lookups.
    @ObservationIgnored private var queue: [String] = []
    /// The open IDs of the works that the listener opened, the latest first.
    @ObservationIgnored private var opened: [String] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private(set) var retry: Task<Void, Never>?
    @ObservationIgnored private var failuresInARow = 0
    @ObservationIgnored private var retired = false
    /// The entries changed since the last write.
    @ObservationIgnored private var isUnsaved = false
    @ObservationIgnored private var savedAt = ContinuousClock.now

    /// `ids` gives the MusicBrainz IDs that name a work for sure, best first.
    init(
        service: PersonFactsService, cacheURL: URL,
        ids: @escaping @MainActor (WorkIndex.Work) -> [String],
        reach: @escaping @MainActor () -> Reach = { .library },
        now: @escaping () -> Date = { .now },
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        jitter: @escaping () -> Double = { Double.random(in: -PersonSweep.jitterDays...PersonSweep.jitterDays) }
    ) {
        self.service = service
        self.ids = ids
        self.reach = reach
        self.now = now
        self.sleep = sleep
        self.jitter = jitter
        file = JSONFileWriter(cacheURL)
        // A file that does not read starts empty, and the lookups fill it again.
        entries = (try? JSONFile.read([String: Entry].self, from: cacheURL)) ?? [:]
    }

    // MARK: Reading

    /// The page reads what is stored and never waits. An old text stays until its new answer arrives.
    func about(_ work: WorkIndex.Work) -> About {
        let ids = ids(work)
        guard let best = ids.first else { return .withoutID }
        for id in ids {
            if let article = entries[id]?.article { return .article(article, musicBrainzID: id) }
        }
        return entries[best] == nil ? .pending : .withoutArticle
    }

    /// The works of the library, those of the first composers of Onboarding first, as in the person pass.
    static func works(of index: WorkIndex) -> [WorkIndex.Work] {
        (LibraryPage.firstComposers(in: index) + index.composers).flatMap(\.works)
    }

    // MARK: Pass

    /// Starts the pass over the works. A pass that runs takes the new order.
    func start(_ works: [WorkIndex.Work]) {
        var seen: Set<String> = []
        let open = works.compactMap { ids($0).first }.filter { isOpen($0) && seen.insert($0).inserted }
        // A work without an answer goes before a check that is due.
        queue = open.filter { entries[$0] == nil } + open.filter { entries[$0] != nil }
        run()
    }

    /// The listener opened the work, so it goes first.
    func prefer(_ work: WorkIndex.Work) {
        guard let id = ids(work).first, isOpen(id) else { return }
        opened.removeAll { $0 == id }
        opened.insert(id, at: 0)
        run()
    }

    /// Returns when the running pass has ended.
    func finish() async { await task?.value }

    func stop() {
        save()
        task?.cancel()
        task = nil
        retry?.cancel()
        retry = nil
        queue = []
        opened = []
        failuresInARow = 0
    }

    func retire() async {
        retired = true
        let running = task
        stop()
        await file.retire()
        await running?.value
    }

    func clear() {
        stop()
        entries = [:]
        file.remove()
    }

    func saved() async { await file.last?.value }

    /// The file is a cache: after a failed write, the next write saves all of it again.
    private func save() {
        guard isUnsaved else { return }
        isUnsaved = false
        savedAt = .now
        file.write(entries)
    }

    private func isOpen(_ id: String) -> Bool {
        guard let entry = entries[id] else { return true }
        return entry.textKey != service.textLanguages().key || entry.due <= now()
    }

    private func run() {
        guard !retired, task == nil else { return }
        retry?.cancel()
        retry = nil
        task = Task(priority: .utility) { await pass() }
    }

    private func pass() async {
        // A stopped pass has given its place away already.
        defer {
            if !Task.isCancelled {
                save()
                task = nil
            }
        }
        while !Task.isCancelled {
            let batch = nextBatch()
            guard !batch.isEmpty else { return }
            do {
                let key = service.textLanguages().key
                let found = try await service.workArticles(musicBrainzIDs: batch)
                try Task.checkCancellation()
                for id in batch { entries[id] = Entry(article: found[id], textKey: key, due: due(found[id])) }
                failuresInARow = 0
                isUnsaved = true
                // One write holds all entries, so a long pass does not write after each batch.
                if savedAt.duration(to: .now) > .seconds(5) { save() }
            } catch {
                guard !Task.isCancelled else { return }
                failuresInARow += 1
                // A batch that fails again and again must not hold up the others.
                if failuresInARow > 1 { opened.removeAll { batch.contains($0) } }
                queue = queue.filter { !batch.contains($0) } + batch
                retryLater()
                return
            }
        }
    }

    private func nextBatch() -> [String] {
        opened.removeAll { !isOpen($0) }
        queue.removeAll { !isOpen($0) }
        let wanted: [String] =
            switch reach() {
            case .nothing: []
            case .openedWorks: opened
            case .library: opened + queue.filter { !opened.contains($0) }
            }
        return Array(wanted.prefix(PersonFactsService.articleBatch))
    }

    /// An article changes rarely. A work that Wikipedia does not know can get an article sooner.
    private func due(_ article: WikipediaArticle?) -> Date {
        let days = Double(article == nil ? PersonSweep.unknownDays : PersonSweep.deadDays) + jitter()
        return now().addingTimeInterval(days * 86_400)
    }

    private func retryLater() {
        let backOff = Double(PersonSweep.backOffSeconds(afterFailures: failuresInARow))
        retry = Task { [weak self, service, sleep] in
            let hold = await service.pacer.hold
            await sleep(.seconds(max(backOff, hold)))
            guard !Task.isCancelled else { return }
            self?.run()
        }
    }
}

extension PersonFactsService {
    /// The works of one round of requests. Wikipedia gives at most 20 leads in one answer.
    static let articleBatch = 20

    /// The article of each MusicBrainz work ID, in the first wanted language that has one. An ID without an entry has
    /// no article. An ID that names two items names none for sure. A request without a usable answer throws.
    ///
    /// A person request asks about one person, because names mix up. An ID cannot, so one request holds many works.
    func workArticles(musicBrainzIDs: [String]) async throws -> [String: WikipediaArticle] {
        // Only UUIDs go into the search, so no text from the tags can change it.
        let ids = Set(musicBrainzIDs.map { $0.lowercased() }.filter { UUID(uuidString: $0) != nil })
        guard !ids.isEmpty else { return [:] }
        let search = "haswbstatement:" + ids.sorted().map { "P435=\($0)" }.joined(separator: "|")
        let hits = try await get(
            Self.wikidata, ["action": "query", "list": "search", "srsearch": search, "srlimit": "50"])
        guard let hits, hits.query?.search != nil else { throw URLError(.cannotParseResponse) }
        let qids = hits.titles.filter(Self.isQID)
        guard !qids.isEmpty else { return [:] }
        let languages = textLanguages().wanted
        let answer = try await get(
            Self.wikidata,
            [
                "action": "wbgetentities", "ids": qids.joined(separator: "|"), "props": "claims|sitelinks",
                "sitefilter": languages.map { "\($0.rawValue)wiki" }.joined(separator: "|"),
            ])
        guard let items = answer?.entities?.values.compactMap(\.wrappedValue) else {
            throw URLError(.cannotParseResponse)
        }
        var named: [String: [WikidataItem]] = [:]
        for item in items where !item.missing {
            for id in Set(item.musicBrainzWorkIDs).intersection(ids) { named[id, default: []].append(item) }
        }
        let matches: [String: WikidataItem] = named.compactMapValues { $0.count == 1 ? $0[0] : nil }
        var articles: [String: WikipediaArticle] = [:]
        for language in languages {
            let titles = matches.filter { articles[$0.key] == nil }.compactMapValues { $0.wikipediaTitle(language) }
            let leads = try await leads(of: Set(titles.values), in: language)
            for (id, title) in titles {
                guard let text = leads[title] else { continue }
                articles[id] = WikipediaArticle(text: text, url: Self.article(title, language))
            }
        }
        return articles
    }

    /// The whole lead of each article, by the title that was asked for.
    private func leads(of titles: Set<String>, in language: AppLanguage) async throws -> [String: String] {
        guard !titles.isEmpty, let api = URL(string: "https://\(language.rawValue).wikipedia.org/w/api.php")
        else { return [:] }
        let answer = try await get(
            api,
            [
                "action": "query", "prop": "extracts", "exintro": "1", "explaintext": "1", "exlimit": "max",
                "redirects": "1", "titles": titles.sorted().joined(separator: "|"),
            ])
        guard let query = answer?.query, let pages = query.pages else { throw URLError(.cannotParseResponse) }
        var texts: [String: String] = [:]
        for page in pages.values.compactMap(\.wrappedValue) {
            let text = page.extract?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let title = page.title, !text.isEmpty { texts[title] = text }
        }
        let renames = Dictionary(
            ((query.normalized ?? []) + (query.redirects ?? [])).map { ($0.from, $0.to) },
            uniquingKeysWith: { first, _ in first })
        var leads: [String: String] = [:]
        for title in titles {
            // A title can be normalised first and redirected then.
            let first = renames[title] ?? title
            leads[title] = texts[first] ?? renames[first].flatMap { texts[$0] }
        }
        return leads
    }
}

extension Enrichment {
    /// The MusicBrainz IDs that name the work for sure, best first: from the tags or chosen by the listener. A link
    /// that the lookup found by title and catalogue number is a guess. MusicBrainz names the whole work of a tagged
    /// movement ID, and that ID goes first.
    func certainMusicBrainzIDs(of work: WorkIndex.Work) -> [String] {
        let id: String
        switch link(of: work) {
        case .tagged(let tagged): id = tagged
        case .found(let chosen) where cache.confirmed.contains(work.id): id = chosen
        case .found, .candidates, .unmatched, .pending: return []
        }
        let whole = facts(of: work)?.id ?? id
        return (whole == id ? [id] : [whole, id]).map { $0.lowercased() }
    }
}
