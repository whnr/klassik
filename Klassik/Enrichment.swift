import Foundation
import Observation

/// Composition dates and MusicBrainz links for the works of the library.
/// Tags are the truth: this only fills gaps. Facts are cached by MusicBrainz ID and fetched once.
@MainActor @Observable
final class Enrichment {
    struct Cache: Codable, Sendable {
        /// Facts by the MusicBrainz ID that the tag or the search gave.
        var works: [String: WorkFacts] = [:]
        /// IDs that MusicBrainz does not know.
        var unknownIDs: Set<String> = []
        /// MusicBrainz IDs of works without one in the tags, by Klassik work ID: a clear match or the
        /// listener's choice.
        var links: [String: String] = [:]
        /// Matches that the listener must confirm once, by Klassik work ID.
        var candidates: [String: [WorkCandidate]] = [:]
        /// Klassik work IDs that found no match, or whose match the listener turned down.
        var unmatched: Set<String> = []
        /// MusicBrainz artist IDs by the composer name in the tags.
        var composerIDs: [String: String] = [:]
        var unknownComposers: Set<String> = []
        /// MusicBrainz IDs of undated works that Wikidata was asked about.
        var askedWikidata: Set<String> = []
        /// Klassik work IDs whose match the listener turned down. They are never looked up again.
        var rejected: Set<String> = []
        /// Klassik work IDs whose link the listener chose. A backup carries only these links.
        var confirmed: Set<String> = []

        init() {}

        /// A cache from an older version lacks the newer fields, and a field that this version does not know stays out.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            works = try values.decodeIfPresent([String: WorkFacts].self, forKey: .works) ?? [:]
            unknownIDs = try values.decodeIfPresent(Set<String>.self, forKey: .unknownIDs) ?? []
            links = try values.decodeIfPresent([String: String].self, forKey: .links) ?? [:]
            candidates = try values.decodeIfPresent([String: [WorkCandidate]].self, forKey: .candidates) ?? [:]
            unmatched = try values.decodeIfPresent(Set<String>.self, forKey: .unmatched) ?? []
            composerIDs = try values.decodeIfPresent([String: String].self, forKey: .composerIDs) ?? [:]
            unknownComposers = try values.decodeIfPresent(Set<String>.self, forKey: .unknownComposers) ?? []
            askedWikidata = try values.decodeIfPresent(Set<String>.self, forKey: .askedWikidata) ?? []
            rejected = try values.decodeIfPresent(Set<String>.self, forKey: .rejected) ?? []
            confirmed = try values.decodeIfPresent(Set<String>.self, forKey: .confirmed) ?? []
        }
    }

    enum Source: Equatable, Sendable {
        case musicBrainz, wikidata

        var title: String {
            switch self {
            case .musicBrainz: "MusicBrainz"
            case .wikidata: "Wikidata"
            }
        }
    }

    /// How a work is linked to MusicBrainz.
    enum Link: Equatable, Sendable {
        /// The WORK tag carries the ID.
        case tagged(String)
        /// A match or the listener found the ID.
        case found(String)
        case candidates([WorkCandidate])
        case unmatched
        /// Not looked up yet.
        case pending
    }

    /// Where the running pass is.
    struct Progress: Equatable, Sendable {
        var done: Int
        var total: Int
        var source: Source = .musicBrainz
    }

    /// What the lookup found for the tagged works of the library.
    struct Summary {
        var works = 0
        var linked = 0
        var dated = 0
        var toConfirm: [WorkIndex.Work] = []
        var unmatched: [WorkIndex.Work] = []
        var pending = 0
    }

    private(set) var cache = Cache()
    /// Lookups that run now: the pass over the library, and single works the listener asked for.
    private(set) var running = 0
    var isRunning: Bool { running > 0 }

    /// True while a pass over the library or a single lookup runs.
    var isBusy: Bool { isPassRunning || running > 0 }

    /// Returns when no lookup runs. A pass that waits behind another one is part of the wait.
    func idle() async {
        while isBusy {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        }
    }
    private var activeSource: Source?
    var progress: Progress? {
        guard let source = activeSource, let value = source == .musicBrainz ? count : wikidataCount else { return nil }
        return Progress(done: value.done, total: value.total, source: source)
    }
    /// Both sources count every tagged work in the library. Untagged albums have no work to look up.
    private var countedIndex: WorkIndex?
    var count: LookupCount? { workCount(for: .musicBrainz) }
    var wikidataCount: LookupCount? { workCount(for: .wikidata) }
    var hasAllDates: Bool {
        guard let count, let wikidataCount else { return false }
        return count.done == count.total && wikidataCount.done == wikidataCount.total
    }
    private(set) var lastError: String?
    private(set) var musicBrainzFailed = false
    private(set) var wikidataFailed = false
    private(set) var musicBrainzRequests = 0
    private(set) var wikidataRequests = 0
    var requests: Int { musicBrainzRequests + wikidataRequests }

    private var musicBrainz: MusicBrainz
    private var wikidata: Wikidata
    @ObservationIgnored private var preferred: [String] = []
    @ObservationIgnored private var firstRows: [String] = []
    @ObservationIgnored private var playing: String?
    private let file: JSONFileWriter
    private let isConnectionGood: @MainActor @Sendable () -> Bool
    /// The library as it is now, for a pass after a wait. Without it, that pass takes the works of the one before.
    private let currentIndex: (@MainActor @Sendable () -> WorkIndex)?
    private let sleep: @Sendable (Duration) async -> Void
    /// A pass started while another runs. It runs after that one, with the newer library.
    private var queued: WorkIndex?
    private var isPassRunning = false
    /// The requests of the pass that runs. They have a task of their own, so that `stop` ends them and no lookup that
    /// the listener asked for.
    @ObservationIgnored private var passLookups: Task<Void, Never>?
    /// Waits after a pass that left something open, then runs the next one.
    @ObservationIgnored private(set) var retry: Task<Void, Never>?
    /// The passes in a row that got no work settled before they failed.
    @ObservationIgnored private var failuresInARow = 0
    /// Changes with each stop. A stopped pass starts no retry.
    @ObservationIgnored private var generation = 0

    init(
        musicBrainz: MusicBrainz = MusicBrainz(), wikidata: Wikidata = Wikidata(),
        cacheURL: URL = .applicationSupportDirectory.appending(path: "enrichment.json"),
        isConnectionGood: @escaping @MainActor @Sendable () -> Bool = { true },
        currentIndex: (@MainActor @Sendable () -> WorkIndex)? = nil,
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.isConnectionGood = isConnectionGood
        self.currentIndex = currentIndex
        self.sleep = sleep
        file = JSONFileWriter(cacheURL)
        self.musicBrainz = musicBrainz
        self.wikidata = wikidata
        // A file that does not read starts empty, and the lookups fill it again.
        cache = (try? JSONFile.read(Cache.self, from: cacheURL)) ?? Cache()
        let musicFetch = musicBrainz.fetch
        self.musicBrainz.fetch = { [weak self] request in
            await self?.recordRequest(.musicBrainz)
            return try await musicFetch(request)
        }
        let dateFetch = wikidata.fetch
        self.wikidata.fetch = { [weak self] request in
            await self?.recordRequest(.wikidata)
            return try await dateFetch(request)
        }
    }

    private func recordRequest(_ source: Source) {
        switch source {
        case .musicBrainz: musicBrainzRequests += 1
        case .wikidata: wikidataRequests += 1
        }
    }

    private func workCount(for source: Source) -> LookupCount? {
        guard let index = countedIndex, !index.albums.isEmpty else { return nil }
        let works = index.composers.flatMap(\.works).filter(\.isTagged)
        let done = works.filter { work in
            guard !needsLookUp(work) else { return false }
            guard source == .wikidata, let facts = facts(of: work) else { return true }
            return facts.composed != nil || cache.askedWikidata.contains(facts.id)
        }.count
        return LookupCount(done: done, total: works.count)
    }

    func prefer(work id: String) {
        preferred.removeAll { $0 == id }
        preferred.insert(id, at: 0)
    }

    func preferPlayingWork(_ id: String?) {
        guard id != playing else { return }
        playing = id
        if let id { prefer(work: id) }
    }

    func preferLibraryWorks(_ ids: [String]) {
        firstRows = ids
    }

    private func nextWork(in pending: [WorkIndex.Work]) -> Int {
        let ranks = Dictionary(
            (preferred + firstRows).enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first })
        return pending.indices.min {
            (ranks[pending[$0].id] ?? Int.max) < (ranks[pending[$1].id] ?? Int.max)
        } ?? 0
    }

    // MARK: Reading

    func link(of work: WorkIndex.Work) -> Link {
        if let id = Self.taggedID(of: work) { return .tagged(id) }
        if let id = cache.links[work.id] { return .found(id) }
        if let found = cache.candidates[work.id] { return .candidates(found) }
        return cache.unmatched.contains(work.id) ? .unmatched : .pending
    }

    func musicBrainzID(of work: WorkIndex.Work) -> String? {
        Self.taggedID(of: work) ?? cache.links[work.id]
    }

    func facts(of work: WorkIndex.Work) -> WorkFacts? {
        musicBrainzID(of: work).flatMap { cache.works[$0] }
    }

    /// When the work was composed, and who says so.
    func composed(_ work: WorkIndex.Work) -> (span: YearSpan, source: Source)? {
        guard let facts = facts(of: work), let span = facts.composed else { return nil }
        return (span, facts.source == .wikidata ? .wikidata : .musicBrainz)
    }

    func summary(of index: WorkIndex) -> Summary {
        var summary = Summary()
        for composer in index.composers {
            for work in composer.works where work.isTagged {
                summary.works += 1
                if composed(work) != nil { summary.dated += 1 }
                switch link(of: work) {
                case .tagged, .found: summary.linked += 1
                case .candidates: summary.toConfirm.append(work)
                case .unmatched: summary.unmatched.append(work)
                case .pending: summary.pending += 1
                }
            }
        }
        return summary
    }

    // MARK: Listener

    func confirm(_ candidate: WorkCandidate, for work: WorkIndex.Work) async {
        accept(candidate.id, for: work.id)
        save()
        await run {
            try await self.lookUp(work, in: [:], complete: false)
            if try await self.askWikidata(ids: self.facts(of: work).map { [$0.id] } ?? []) == false {
                self.wikidataFailed = true
                throw Web.Failure.http(503)
            }
        }
        retryIfNeeded()
    }

    func reject(_ work: WorkIndex.Work) {
        turnDown(work.id)
        save()
    }

    /// Takes the decisions of a backup. The next pass loads the facts of the works.
    func restore(_ decisions: [Backup.Decisions.WorkDecision]) {
        for decision in decisions {
            switch decision.musicBrainz {
            case .item(let id): accept(id, for: decision.key)
            case .noMatch: turnDown(decision.key)
            }
        }
        save()
    }

    private func accept(_ id: String, for key: String) {
        cache.candidates[key] = nil
        cache.unmatched.remove(key)
        cache.rejected.remove(key)
        cache.links[key] = id
        cache.confirmed.insert(key)
    }

    private func turnDown(_ key: String) {
        cache.candidates[key] = nil
        cache.links[key] = nil
        cache.confirmed.remove(key)
        cache.unmatched.insert(key)
        cache.rejected.insert(key)
    }

    /// Forgets what Klassik knows about the work and asks again, for example after a fix in MusicBrainz.
    /// A match the listener confirmed stays.
    func lookUpAgain(_ work: WorkIndex.Work) async {
        if let id = musicBrainzID(of: work) {
            cache.works[id] = nil
            cache.unknownIDs.remove(id)
            cache.askedWikidata.remove(id)
        } else {
            cache.candidates[work.id] = nil
            cache.unmatched.remove(work.id)
            cache.rejected.remove(work.id)
        }
        await run {
            try await self.lookUp(work, in: [:], complete: false)
            if try await self.askWikidata(ids: self.facts(of: work).map { [$0.id] } ?? []) == false {
                self.wikidataFailed = true
                throw Web.Failure.http(503)
            }
        }
        retryIfNeeded()
    }

    /// Asks again for every work and composer without a match, for example after many fixes in MusicBrainz.
    func lookUpMissingAgain(_ index: WorkIndex) async {
        cache.unmatched = cache.rejected
        cache.unknownIDs = []
        cache.unknownComposers = []
        cache.askedWikidata = []
        await enrich(index)
    }

    // MARK: Lookup

    /// Looks up every tagged work that is open. Failed works remain open for the next pass.
    func enrich(_ index: WorkIndex) async {
        guard !isPassRunning else {
            countedIndex = index
            queued = index
            return
        }
        // This pass takes the place of the one that waits.
        retry?.cancel()
        retry = nil
        await pass(index)
    }

    private func pass(_ index: WorkIndex) async {
        let generation = generation
        isPassRunning = true
        countedIndex = index
        if firstRows.isEmpty {
            firstRows = LibraryPage.firstComposers(in: index).flatMap(\.works).map(\.id)
        }
        musicBrainzFailed = false
        wikidataFailed = false
        let before = (count?.done ?? 0) + (wikidataCount?.done ?? 0)
        let lookups = Task {
            await run {
                try await self.enrichWorks(index)
            }
        }
        passLookups = lookups
        await lookups.value
        passLookups = nil
        activeSource = nil
        isPassRunning = false
        if let next = queued {
            queued = nil
            await pass(next)
            return
        }
        guard generation == self.generation else { return }
        if hasAllDates || index.albums.isEmpty {
            failuresInARow = 0
            retry = nil
        } else {
            if (count?.done ?? 0) + (wikidataCount?.done ?? 0) > before { failuresInARow = 0 }
            failuresInARow += 1
            retryLater(index)
        }
    }

    private struct Browse {
        var known: [String: MusicBrainz.Work] = [:]
        var nextOffset: Int?
        var complete = false
    }

    private func enrichWorks(_ index: WorkIndex) async throws {
        var pending = index.composers.flatMap(\.works).filter { $0.isTagged && needsLookUp($0) }
        var browses: [String: Browse] = [:]
        let raw = MusicBrainz.WorkCache()
        var failure: Error?
        while !pending.isEmpty {
            try Task.checkCancellation()
            guard isConnectionGood() else {
                musicBrainzFailed = true
                failure = URLError(.notConnectedToInternet)
                break
            }
            let position = nextWork(in: pending)
            let work = pending.remove(at: position)
            guard needsLookUp(work) else { continue }
            activeSource = .musicBrainz
            do {
                // A listener's tagged or numbered work does not wait for a composer catalogue.
                let direct = musicBrainzID(of: work) != nil || CatalogueNumber.find(in: work.title) != nil
                let urgent = preferred.contains(work.id) && direct
                if !urgent, musicBrainzID(of: work) == nil || cache.composerIDs[work.composer] != nil {
                    if browses[work.composer]?.nextOffset != nil || browses[work.composer] == nil {
                        let budget = pending.filter { $0.composer == work.composer && needsLookUp($0) }.count + 1
                        do {
                            if let browse = browses[work.composer] {
                                browses[work.composer] = try await browsePage(
                                    work.composer, browse: browse, budget: budget, raw: raw)
                            } else {
                                browses[work.composer] = try await prepareBrowse(work, budget: budget)
                            }
                        } catch {
                            try Task.checkCancellation()
                            // A catalogue is an optimization. A failure leaves the individual lookup available.
                            browses[work.composer] = Browse()
                        }
                        pending.insert(work, at: position)
                        continue
                    }
                }
                let browse = browses[work.composer] ?? Browse()
                try await ask(for: work, in: browse.known, complete: browse.complete, raw: raw)
                save()
                if needsLookUp(work) {
                    // A search just found an ID. Choose again before the request for its facts.
                    pending.insert(work, at: position)
                    continue
                }
                if preferred.contains(work.id), let facts = facts(of: work), facts.composed == nil,
                    !cache.askedWikidata.contains(facts.id)
                {
                    activeSource = .wikidata
                    if try await askWikidata(ids: [facts.id]) == false {
                        wikidataFailed = true
                        failure = Web.Failure.http(503)
                    }
                }
            } catch {
                try Task.checkCancellation()
                musicBrainzFailed = true
                failure = error
                // The rest of the library can still make progress. This work stays open for the next pass.
                browses[work.composer] = Browse()
            }
            save()
        }
        activeSource = .wikidata
        if isConnectionGood(), try await askWikidata() == false {
            wikidataFailed = true
            failure = failure ?? Web.Failure.http(503)
        }
        if let count, let wikidataCount, count.done == wikidataCount.done { wikidataFailed = false }
        if let failure, !hasAllDates { throw failure }
    }

    private func retryIfNeeded() {
        guard !isPassRunning, retry == nil, !hasAllDates,
            let index = currentIndex?() ?? countedIndex, !index.albums.isEmpty
        else { return }
        failuresInARow = max(1, failuresInARow)
        retryLater(index)
    }

    /// The first retry waits a minute. The pacer honors longer holds from the source.
    private func retryLater(_ index: WorkIndex) {
        let wait = PersonSweep.backOffSeconds(afterFailures: failuresInARow)
        retry = Task { [weak self, sleep = self.sleep] in
            await sleep(.seconds(wait))
            // Without a connection no request goes out, and the wait does not grow.
            while !Task.isCancelled, self?.isConnectionGood() == false {
                await sleep(PersonSweep.connectionCheck)
            }
            guard !Task.isCancelled, let self else { return }
            // An edit of the classical filter during the wait can keep works out.
            await self.pass(self.currentIndex?() ?? index)
        }
    }

    /// Ends the pass, the one that waits behind it and the wait for the next one, and forgets the counts. No further
    /// request goes out for these works. The next `enrich` starts after the last answer is in.
    func stop() {
        passLookups?.cancel()
        queued = nil
        lastError = nil
        countedIndex = nil
        activeSource = nil
        musicBrainzFailed = false
        wikidataFailed = false
        preferred = []
        playing = nil
        firstRows = []
        generation += 1
        failuresInARow = 0
        retry?.cancel()
        retry = nil
    }

    private func needsLookUp(_ work: WorkIndex.Work) -> Bool {
        switch link(of: work) {
        case .tagged(let id), .found(let id): cache.works[id] == nil && !cache.unknownIDs.contains(id)
        case .pending: true
        case .candidates, .unmatched: false
        }
    }

    /// One catalogue page gets its own turn, so a newly opened work can pass the remaining pages.
    private func prepareBrowse(_ work: WorkIndex.Work, budget: Int) async throws -> Browse {
        guard budget >= 2 else { return Browse() }
        try await lookUpComposerID(work.composer)
        return Browse(nextOffset: cache.composerIDs[work.composer] == nil ? nil : 0)
    }

    private func browsePage(
        _ composer: String, browse: Browse, budget: Int, raw: MusicBrainz.WorkCache
    ) async throws -> Browse {
        guard let id = cache.composerIDs[composer], let offset = browse.nextOffset else { return browse }
        let page = try await musicBrainz.works(composerID: id, offset: offset)
        var result = browse
        for work in page.works { result.known[work.id] = work }
        await raw.add(result.known)
        let pages = (page.total + MusicBrainz.pageSize - 1) / MusicBrainz.pageSize
        let next = offset + MusicBrainz.pageSize
        result.complete = page.total > 0 && result.known.count >= page.total
        result.nextOffset = pages < budget && next < page.total && !page.works.isEmpty ? next : nil
        return result
    }

    private func lookUp(_ work: WorkIndex.Work, in known: [String: MusicBrainz.Work], complete: Bool) async throws {
        while needsLookUp(work) {
            try await ask(for: work, in: known, complete: complete)
        }
    }

    /// `known` holds listed works of the composer. If `complete`, it holds all of them and no search is needed.
    private func ask(
        for work: WorkIndex.Work, in known: [String: MusicBrainz.Work], complete: Bool,
        raw: MusicBrainz.WorkCache? = nil
    ) async throws {
        try Task.checkCancellation()
        if let id = musicBrainzID(of: work) {
            guard cache.works[id] == nil, !cache.unknownIDs.contains(id) else { return }
            if var facts = try await musicBrainz.work(id: id, known: known, raw: raw) {
                try Task.checkCancellation()
                if facts.composed == nil,
                    let known = cache.works.values.first(where: { $0.id == facts.id && $0.composed != nil })
                {
                    facts.composed = known.composed
                    facts.source = known.source
                }
                cache.works[id] = facts
                if let composerID = facts.composerID { cache.composerIDs[work.composer] = composerID }
            } else {
                cache.unknownIDs.insert(id)
            }
            return
        }
        var found: [WorkCandidate] = []
        var byCatalogue = true
        if let composerID = cache.composerIDs[work.composer], !known.isEmpty {
            (found, byCatalogue) = MusicBrainz.candidates(
                in: Array(known.values), composerID: composerID, title: work.title)
        }
        if found.isEmpty, !complete, let catalogue = CatalogueNumber.find(in: work.title) {
            found = try await musicBrainz.candidates(composer: work.composer, catalogue: catalogue)
            byCatalogue = true
        }
        // A restore can bring the listener's decision while the search runs. The decision wins.
        guard !cache.rejected.contains(work.id) else { return }
        guard cache.links[work.id] == nil else { return }
        // Two works with the same words but no shared catalogue number are two works, not two spellings.
        let best = byCatalogue ? MusicBrainz.confident(found, for: work.title) : (found.count == 1 ? found.first : nil)
        if let best {
            cache.links[work.id] = best.id
        } else if found.isEmpty {
            cache.unmatched.insert(work.id)
        } else {
            cache.candidates[work.id] = Array(found.prefix(5))
        }
    }

    /// A known work gives the ID. Without one, the catalogue needs a name search.
    private func lookUpComposerID(_ name: String) async throws {
        guard cache.composerIDs[name] == nil else { return }
        if let composer = countedIndex?.composer(named: name),
            let id = composer.works.lazy.compactMap({ self.facts(of: $0)?.composerID }).first
        {
            cache.composerIDs[name] = id
            return
        }
        guard !cache.unknownComposers.contains(name), name != Song.unknownComposer else { return }
        if let id = try await musicBrainz.composerID(named: name) {
            cache.composerIDs[name] = id
        } else {
            cache.unknownComposers.insert(name)
        }
    }

    /// Asks Wikidata for the works that MusicBrainz has no date for, many works in one query. Returns false when a
    /// query got no answer.
    @discardableResult private func askWikidata(ids: [String]? = nil) async throws -> Bool {
        var answered = true
        let facts = countedIndex.map { $0.composers.flatMap(\.works).compactMap { self.facts(of: $0) } }
            ?? Array(cache.works.values)
        let undated = ids?.filter { id in
            cache.works.values.contains { $0.id == id && $0.composed == nil } && !cache.askedWikidata.contains(id)
        } ?? Set(
            facts.filter { $0.composed == nil && !cache.askedWikidata.contains($0.id) }.map(\.id)
        ).sorted()
        for start in stride(from: 0, to: undated.count, by: Wikidata.batchSize) {
            try Task.checkCancellation()
            let batch = Array(undated[start..<min(start + Wikidata.batchSize, undated.count)])
            // Wikidata only fills gaps, so its failure does not end the pass.
            let years: [String: Int]
            do {
                years = try await wikidata.published(musicBrainzIDs: batch)
            } catch {
                try Task.checkCancellation()
                answered = false
                continue
            }
            try Task.checkCancellation()
            for key in cache.works.keys {
                guard let facts = cache.works[key], facts.composed == nil, let year = years[facts.id] else { continue }
                cache.works[key]?.composed = YearSpan(year)
                cache.works[key]?.source = .wikidata
            }
            cache.askedWikidata.formUnion(batch)
            save()
        }
        return answered
    }

    private func run(_ body: @MainActor () async throws -> Void) async {
        running += 1
        defer {
            running -= 1
            save()
        }
        do {
            try await body()
            lastError = nil
        } catch {
            if !Task.isCancelled { lastError = Web.lookupErrorText(error) }
        }
    }

    /// The file is a cache: after a failed write, the next lookup saves all of it again.
    private func save() { file.write(cache) }

    func clear() {
        cache = Cache()
        file.remove()
    }

    private static func taggedID(of work: WorkIndex.Work) -> String? {
        WorkKind.musicBrainz.value(in: work.id)
    }
}

extension Enrichment {
    /// UI tests pass MusicBrainz and Wikidata answers in `LaunchVariable.musicBrainzStub`, so the screen walk does not
    /// depend on the network. Release builds always ask the services.
    static func forLaunch(library: Library, isConnectionGood: @escaping @MainActor @Sendable () -> Bool) -> Enrichment {
        #if DEBUG
            if let json = LaunchVariable.musicBrainzStub.value,
                let bodies = try? JSONDecoder().decode([String: String].self, from: Data(json.utf8))
            {
                let fetch: Web.Fetch = { request in
                    let body = request.url.flatMap { bodies[stubKey($0)] }
                    return .init(data: Data((body ?? "").utf8), status: body == nil ? 404 : 200)
                }
                // Real request pacing keeps background work observable while XCTest waits for the refresh control to settle.
                let paced = LaunchArgument.paceLookups.isSet()
                // A pass that stands after its first request keeps the lookup line on the screen for the walk.
                let held = LaunchArgument.holdLookups.isSet()
                return Enrichment(
                    musicBrainz: MusicBrainz(
                        fetch: fetch, pacer: paced ? .musicBrainz : Pacer(interval: held ? 600 : 0)),
                    wikidata: Wikidata(fetch: fetch, pacer: paced ? .wikidata : Pacer(interval: 0)),
                    isConnectionGood: isConnectionGood, currentIndex: { library.index })
            }
        #endif
        return Enrichment(isConnectionGood: isConnectionGood, currentIndex: { library.index })
    }

    #if DEBUG
        /// "work/<id>", "work?<query>", "artist?<query>", "work?artist=<id>&offset=<n>", or
        /// "sparql?<MusicBrainz IDs, sorted, joined by commas>".
        nonisolated static func stubKey(_ url: URL) -> String {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            if url.host == "query.wikidata.org" {
                let ids = (value("query") ?? "").split(separator: "\"").filter { UUID(uuidString: String($0)) != nil }
                return "sparql?" + ids.map(String.init).sorted().joined(separator: ",")
            }
            let path = url.path.replacingOccurrences(of: "/ws/2/", with: "")
            if path.contains("/") { return path }
            if let artist = value("artist") { return "\(path)?artist=\(artist)&offset=\(value("offset") ?? "0")" }
            return path + (value("query").map { "?" + $0 } ?? "")
        }
    #endif
}
