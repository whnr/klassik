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
        /// The stored articles are not read yet, so no line can say anything true.
        case loading
        /// No tag and no listener gave the work a MusicBrainz ID.
        case withoutID
        case pending
        case withoutArticle
        case article(WikipediaArticle, musicBrainzID: String)
    }

    /// What the connection lets the pass ask for.
    enum Reach {
        case nothing
        /// A metered or Low Data Mode connection carries the works that the listener opens.
        case openedWorks
        case library
    }

    /// The answer for one MusicBrainz work ID. Without an article, no article is about the work for sure.
    struct Entry: Codable, Equatable, Sendable {
        var article: WikipediaArticle?
        /// The languages (`TextLanguages.key`) that the lookup asked for.
        var textKey: String
        /// When the pass asks again.
        var due: Date
    }

    /// New IDs of works that nobody opened wait this long, so that one round of requests asks about many works.
    static let gathering = Duration.seconds(60)
    /// One write holds all entries, so a long pass writes once in this time.
    private static let saveInterval = Duration.seconds(60)

    private(set) var entries: [String: Entry] = [:]
    private var isLoaded = false

    @ObservationIgnored private var service: PersonFactsService
    private let file: JSONFileWriter
    private let identity: @MainActor (WorkIndex.Work) -> Enrichment.Identity
    private let reach: @MainActor () -> Reach
    private let now: () -> Date
    private let sleep: @Sendable (Duration) async -> Void
    private let jitter: () -> Double
    /// The works of the library, in the order of their lookups.
    @ObservationIgnored private var works: [WorkIndex.Work] = []
    /// The open IDs of `works`.
    @ObservationIgnored private var queue: [String] = []
    /// The last works that the listener opened, the latest first. One without an ID can get one later.
    @ObservationIgnored private var opened: [WorkIndex.Work] = []
    @ObservationIgnored private var visibleWork: WorkIndex.Work?
    /// The system took the background time away. Until the app returns or a new pass starts, no round starts.
    @ObservationIgnored private var expired = false
    /// The opened IDs whose rounds failed again and again. They stay open, but they do not go first.
    @ObservationIgnored private var postponed: Set<String> = []
    /// The IDs that the running round asks about.
    @ObservationIgnored private var batch: [String] = []
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Waits after a failure. Until it ends, nothing starts a round, not even an opened work.
    @ObservationIgnored private(set) var retry: Task<Void, Never>?
    /// Waits for more new IDs.
    @ObservationIgnored private var gatherer: Task<Void, Never>?
    @ObservationIgnored private var failuresInARow = 0
    @ObservationIgnored private var retired = false
    /// The entries changed since the last write.
    @ObservationIgnored private var isUnsaved = false
    @ObservationIgnored private var savedAt = ContinuousClock.now

    /// The cache has its own folder, which stays out of the device backup: Wikipedia can supply the texts again.
    init(
        service: PersonFactsService, cacheURL: URL,
        identity: @escaping @MainActor (WorkIndex.Work) -> Enrichment.Identity,
        reach: @escaping @MainActor () -> Reach = { .library },
        now: @escaping () -> Date = { .now },
        // A cancelled sleep ends early, and each caller then checks for the cancellation.
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        jitter: @escaping () -> Double = { Double.random(in: -PersonSweep.jitterDays...PersonSweep.jitterDays) }
    ) {
        self.service = service
        self.identity = identity
        self.reach = reach
        self.now = now
        self.sleep = sleep
        self.jitter = jitter
        file = JSONFileWriter(cacheURL)
        let folder = cacheURL.deletingLastPathComponent()
        // The first write makes a missing folder.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folder.excludeFromBackup()
        let fetch = service.fetch
        self.service.fetch = { [weak self] request in
            try await self?.willSend()
            return try await fetch(request)
        }
        loading = Task { [weak self] in await self?.load(from: cacheURL) }
    }

    /// The file can hold the texts of thousands of works, so the main thread does not read it.
    private func load(from url: URL) async {
        let stored = await Task.detached(priority: .userInitiated) {
            // A file that does not read starts empty, and the lookups fill it again.
            (try? JSONFile.read([String: Entry].self, from: url)) ?? [:]
        }.value
        guard !Task.isCancelled else { return }
        entries = stored
        isLoaded = true
        refresh()
    }

    // MARK: Reading

    /// The page reads what is stored and never waits. An old text stays until its new answer arrives.
    func about(_ work: WorkIndex.Work) -> About {
        switch identity(work) {
        case .withoutID: return .withoutID
        case .pending: return .pending
        case .certain(let id):
            guard isLoaded else { return .loading }
            guard let entry = entries[id] else { return .pending }
            if let article = entry.article { return .article(article, musicBrainzID: id) }
            // An answer for other languages says nothing about the languages of now.
            return entry.textKey == service.textLanguages().key ? .withoutArticle : .pending
        }
    }

    /// The works of the library, those of the first composers of Onboarding first, as in the person pass.
    static func works(of index: WorkIndex) -> [WorkIndex.Work] {
        (LibraryPage.firstComposers(in: index) + index.composers).flatMap(\.works)
    }

    // MARK: Pass

    /// Starts the pass over the works. A pass that runs takes the new order.
    func start(_ works: [WorkIndex.Work]) {
        self.works = works
        expired = false
        refresh()
    }

    /// The listener opened the work, so it goes first, also when its ID arrives later.
    func prefer(_ work: WorkIndex.Work) {
        opened.removeAll { $0.id == work.id }
        opened.insert(work, at: 0)
        opened = Array(opened.prefix(PersonFactsService.articleBatch))
        let named = identity(work)
        if case .certain(let id) = named { postponed.remove(id) }
        trace("opened \(named), loaded \(isLoaded), running \(task != nil), waiting \(retry != nil)")
        run()
    }

    func pageOpened(_ work: WorkIndex.Work) {
        visibleWork = work
        prefer(work)
    }

    func pageClosed(_ work: WorkIndex.Work) {
        if visibleWork?.id == work.id { visibleWork = nil }
    }

    /// Keeps the works and their queue, so that the return does not need to walk the library. The wait for new IDs
    /// goes on too, because the queue does not hold them yet.
    func expireBackgroundPass() {
        endRound()
        expired = true
        trace("expired")
    }

    func resumeAfterBackgroundExpiry() {
        guard expired else { return }
        expired = false
        if let visibleWork { prefer(visibleWork) } else { run() }
    }

    /// The IDs that name the works changed: MusicBrainz answered, or the listener chose a match.
    func identitiesChanged() {
        guard !retired, !works.isEmpty || !opened.isEmpty else { return }
        if !openedIDs().isEmpty { run() }
        guard gatherer == nil else { return }
        gatherer = Task { [weak self, sleep] in
            await sleep(Self.gathering)
            guard !Task.isCancelled, let self else { return }
            self.gatherer = nil
            self.refresh()
        }
    }

    /// Returns when the stored articles are read and the running pass has ended.
    func finish() async {
        await loading?.value
        await task?.value
    }

    private func endRound() {
        save()
        task?.cancel()
        task = nil
        retry?.cancel()
        retry = nil
        failuresInARow = 0
    }

    func stop() {
        endRound()
        gatherer?.cancel()
        gatherer = nil
        works = []
        queue = []
        opened = []
        visibleWork = nil
        expired = false
        postponed = []
        trace("stopped")
    }

    func retire() async {
        retired = true
        let running = task
        loading?.cancel()
        stop()
        await file.retire()
        await running?.value
    }

    func clear() {
        loading?.cancel()
        stop()
        entries = [:]
        isUnsaved = false
        isLoaded = true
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

    /// Reads the IDs of the library again, and forgets the articles of works that left it.
    private func refresh() {
        guard isLoaded, !retired else { return }
        let key = service.textLanguages().key
        var named: Set<String> = []
        var open: [String] = []
        var isSettled = !works.isEmpty
        for work in works {
            switch identity(work) {
            case .withoutID: continue
            // A stored article can belong to this work, so nothing is forgotten yet.
            case .pending: isSettled = false
            case .certain(let id):
                if named.insert(id).inserted, isOpen(id, key) { open.append(id) }
            }
        }
        // A work without an answer goes before a check that is due.
        queue = open.filter { entries[$0] == nil } + open.filter { entries[$0] != nil }
        if isSettled, entries.keys.contains(where: { !named.contains($0) }) {
            entries = entries.filter { named.contains($0.key) }
            isUnsaved = true
        }
        run()
    }

    private func isOpen(_ id: String, _ textKey: String) -> Bool {
        guard let entry = entries[id] else { return true }
        return entry.textKey != textKey || entry.due <= now()
    }

    /// The open IDs of the opened works.
    private func openedIDs() -> [String] {
        let key = service.textLanguages().key
        var ids: [String] = []
        for work in opened {
            guard case .certain(let id) = identity(work), isOpen(id, key), !ids.contains(id) else { continue }
            ids.append(id)
        }
        return ids
    }

    private func run() {
        guard isLoaded, !retired, !expired, task == nil, retry == nil else { return }
        // The listener can look at the page of any round, also of one that started before. At a low priority, a busy
        // device holds the few small requests back for a long time.
        task = Task(priority: .userInitiated) { await pass() }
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
            self.batch = batch
            trace("round of \(batch.count)")
            // A change of the fallback language during the round must not mark its answer with the new languages.
            let languages = service.textLanguages()
            do {
                let found = try await service.workArticles(musicBrainzIDs: batch, in: languages)
                try Task.checkCancellation()
                for id in batch {
                    entries[id] = Entry(article: found[id], textKey: languages.key, due: due(found[id]))
                }
                postponed.subtract(batch)
                failuresInARow = 0
                trace("answer with \(found.count)")
                isUnsaved = true
                if savedAt.duration(to: .now) > Self.saveInterval { save() }
            } catch {
                guard !Task.isCancelled else { return }
                trace("failed: \(error)")
                // The connection changed, and that is no failure. The next batch holds what it allows now.
                guard allows(batch) else { continue }
                failuresInARow += 1
                // A batch that fails again and again must not hold up the others.
                if failuresInARow > 1 { postponed.formUnion(batch) }
                queue = queue.filter { !batch.contains($0) } + batch
                retryLater()
                return
            }
        }
    }

    private func nextBatch() -> [String] {
        let key = service.textLanguages().key
        queue.removeAll { !isOpen($0, key) }
        let wanted: [String]
        switch reach() {
        case .nothing: wanted = []
        case .openedWorks: wanted = openedIDs()
        case .library:
            let opened = openedIDs()
            let first = opened.filter { !postponed.contains($0) }
            let others = queue.filter { !first.contains($0) }
            // An opened work can be missing in the library of now.
            wanted = first + others + opened.filter { !first.contains($0) && !others.contains($0) }
        }
        return Array(wanted.prefix(PersonFactsService.articleBatch))
    }

    private func allows(_ batch: [String]) -> Bool {
        switch reach() {
        case .nothing: false
        case .openedWorks: Set(batch).isSubset(of: openedIDs())
        case .library: true
        }
    }

    /// A round has up to four requests, and the connection can change between them.
    private func willSend() throws {
        guard !retired else { throw CancellationError() }
        guard allows(batch) else { throw URLError(.notConnectedToInternet) }
        trace("request")
    }

    /// The times tell a walk whether a request waits, failed or never went out.
    private func trace(_ event: @autoclosure () -> String) {
        #if DEBUG
            guard let path = LaunchVariable.articleTrace.value, let file = fopen(path, "a") else { return }
            fputs("\(Date.now.timeIntervalSince1970) \(event())\n", file)
            fclose(file)
        #endif
    }

    /// An article changes rarely. A work without one can get one sooner.
    private func due(_ article: WikipediaArticle?) -> Date {
        let days = Double(article == nil ? PersonSweep.unknownDays : PersonSweep.deadDays) + jitter()
        return now().addingTimeInterval(days * 86_400)
    }

    private func retryLater() {
        let backOff = Double(PersonSweep.backOffSeconds(afterFailures: failuresInARow))
        retry = Task { [weak self, service, sleep] in
            let hold = await service.pacer.hold
            await sleep(.seconds(max(backOff, hold)))
            guard !Task.isCancelled, let self else { return }
            self.retry = nil
            self.run()
        }
    }
}

extension WorkArticles.Reach {
    /// The pass over the library pauses on a metered connection and in Low Data Mode (ADR 0042).
    @MainActor init(_ connection: ServerConnection) {
        switch connection.immediateOffline {
        case .offline(.chosen), .offline(.noNetwork):
            self = .nothing
        case .online, .offline(.serverDoesNotAnswer):
            // Wikimedia can answer when the music server cannot.
            self = connection.suitsLongRuns && !connection.network.constrained ? .library : .openedWorks
        }
    }
}

extension PersonFactsService {
    /// The works of one round of requests. Wikipedia gives at most 20 leads in one answer.
    static let articleBatch = 20

    /// The article of each MusicBrainz work ID, in the first of the languages that has one. An ID without an entry has
    /// no article for sure. A request without a usable answer throws.
    ///
    /// A person request asks about one person, because names mix up. An ID cannot, so one request holds many works.
    func workArticles(
        musicBrainzIDs: [String], in languages: TextLanguages
    ) async throws -> [String: WikipediaArticle] {
        // Only UUIDs go into the search, so no text from the tags can change it.
        let ids = Set(musicBrainzIDs.map { $0.lowercased() }.filter { UUID(uuidString: $0) != nil }).sorted()
        guard !ids.isEmpty else { return [:] }
        let search = "haswbstatement:" + ids.map { "P435=\($0)" }.joined(separator: "|")
        let hits = try await get(
            Self.wikidata, ["action": "query", "list": "search", "srsearch": search, "srlimit": "50"])
        guard let hits, hits.query?.search != nil else { throw URLError(.cannotParseResponse) }
        guard hits.isWhole else {
            // The items that the answer leaves out can name an ID a second time.
            guard ids.count > 1 else { return [:] }
            let half = ids.count / 2
            let first = try await workArticles(musicBrainzIDs: Array(ids[..<half]), in: languages)
            let second = try await workArticles(musicBrainzIDs: Array(ids[half...]), in: languages)
            return first.merging(second) { found, _ in found }
        }
        let qids = hits.titles.filter(Self.isQID)
        guard !qids.isEmpty else { return [:] }
        let items = try await self.items(qids, languages)
        var named: [String: [String]] = [:]
        for (qid, item) in items {
            for id in Set(item.musicBrainzWorkIDs).intersection(ids) { named[id, default: []].append(qid) }
        }
        // An ID that names two items names none for sure.
        let matches: [String: String] = named.compactMapValues { $0.count == 1 ? $0[0] : nil }
            .filter { items[$0.value]?.isMusicalWork == true }
        var articles: [String: WikipediaArticle] = [:]
        for language in languages.wanted {
            var titles: [String: String] = [:]
            for qid in Set(matches.filter { articles[$0.key] == nil }.values) {
                titles[qid] = items[qid]?.wikipediaTitle(language)
            }
            let leads = try await self.leads(of: titles, in: language)
            for (id, qid) in matches where articles[id] == nil {
                guard let lead = leads[qid] else { continue }
                articles[id] = WikipediaArticle(text: lead.text, url: Self.article(lead.title, language))
            }
        }
        return articles
    }

    /// The items by QID. An item that the answer leaves out could name an ID too, so a part is no answer.
    private func items(_ qids: [String], _ languages: TextLanguages) async throws -> [String: WikidataItem] {
        let answer = try await get(
            Self.wikidata,
            [
                "action": "wbgetentities", "ids": qids.joined(separator: "|"), "props": "claims|sitelinks",
                "sitefilter": languages.wanted.map { "\($0.rawValue)wiki" }.joined(separator: "|"),
            ])
        var items: [String: WikidataItem] = [:]
        for qid in qids {
            guard let item = answer?.entities?[qid]?.wrappedValue else { throw URLError(.cannotParseResponse) }
            if !item.missing { items[qid] = item }
        }
        return items
    }

    /// The title and the whole lead of each article, by the QID of its item. `titles` are the sitelinks by QID. A
    /// sitelink can redirect to an article about something else, so the final page must name the item itself.
    private func leads(
        of titles: [String: String], in language: AppLanguage
    ) async throws -> [String: (title: String, text: String)] {
        guard !titles.isEmpty, let api = URL(string: "https://\(language.rawValue).wikipedia.org/w/api.php")
        else { return [:] }
        let answer = try await get(
            api,
            [
                "action": "query", "prop": "extracts|pageprops", "exintro": "1", "explaintext": "1",
                "exlimit": "max", "ppprop": "wikibase_item|disambiguation", "redirects": "1",
                "titles": titles.values.sorted().joined(separator: "|"),
            ])
        guard let answer, answer.isWhole, let pages = answer.query?.pages else {
            throw URLError(.cannotParseResponse)
        }
        var leads: [String: (title: String, text: String)] = [:]
        for page in pages.values.compactMap(\.wrappedValue) {
            guard let title = page.title, let qid = page.pageprops?["wikibase_item"]?.wrappedValue,
                titles[qid] != nil, page.pageprops?["disambiguation"] == nil
            else { continue }
            let text = page.extract?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.isEmpty { leads[qid] = (title, text) }
        }
        return leads
    }
}
