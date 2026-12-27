import Foundation
import Observation

/// Composition dates, MusicBrainz links and composer dates for the works of the library.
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
        var composers: [String: ComposerFacts] = [:]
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

        /// A cache from an older version lacks the newer fields.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            works = try values.decodeIfPresent([String: WorkFacts].self, forKey: .works) ?? [:]
            unknownIDs = try values.decodeIfPresent(Set<String>.self, forKey: .unknownIDs) ?? []
            links = try values.decodeIfPresent([String: String].self, forKey: .links) ?? [:]
            candidates = try values.decodeIfPresent([String: [WorkCandidate]].self, forKey: .candidates) ?? [:]
            unmatched = try values.decodeIfPresent(Set<String>.self, forKey: .unmatched) ?? []
            composers = try values.decodeIfPresent([String: ComposerFacts].self, forKey: .composers) ?? [:]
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
        var composer: String?
    }

    /// What the lookup found for the tagged works of the library.
    struct Summary {
        var works = 0
        var linked = 0
        var dated = 0
        var toConfirm: [WorkIndex.Work] = []
        var unmatched: [WorkIndex.Work] = []
        var pending = 0
        var composers = 0
        var composersWithDates = 0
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
    private(set) var progress: Progress?
    /// How many tagged works of the library need no lookup any more, for the lookup line. Nil before the first pass.
    private(set) var count: LookupCount?
    /// True when the last pass also got every date that `count` does not show: the life dates of the composers and
    /// the work dates that only Wikidata has.
    private(set) var hasAllDates = false
    private(set) var lastError: String?
    /// Requests sent since the app started, to show how much the lookup costs.
    private(set) var requests = 0

    private let musicBrainz: MusicBrainz
    private let wikidata: Wikidata
    private let cacheURL: URL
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
    /// How often MusicBrainz failed for a work, by Klassik work ID, since its last answer for that work.
    @ObservationIgnored private var failures: [String: Int] = [:]
    /// A work that failed this often goes to the end of the pass.
    private static let failuresInPlace = 2
    /// Changes with each stop. A stopped pass starts no retry.
    @ObservationIgnored private var generation = 0
    private var saving: Task<Void, Never>?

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
        self.cacheURL = cacheURL
        self.musicBrainz = musicBrainz
        self.wikidata = wikidata
        if let data = try? Data(contentsOf: cacheURL), let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            self.cache = cache
        }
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

    func composer(named name: String) -> ComposerFacts? {
        cache.composerIDs[name].flatMap { cache.composers[$0] }
    }

    func summary(of index: WorkIndex) -> Summary {
        var summary = Summary()
        for composer in index.composers {
            let works = composer.works.filter(\.isTagged)
            guard !works.isEmpty else { continue }
            summary.composers += 1
            if let facts = self.composer(named: composer.name), facts.born != nil {
                summary.composersWithDates += 1
            }
            for work in works {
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
            try await self.lookUpComposerDates(work.composer, works: [work])
            try await self.askWikidata()
        }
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
            try await self.lookUpComposerDates(work.composer, works: [work])
            try await self.askWikidata()
        }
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

    /// Looks up every tagged work and composer that is not in the cache yet, composer by composer.
    /// A network failure ends the pass. A later one goes on from there by itself, after a growing wait.
    func enrich(_ index: WorkIndex) async {
        guard !isPassRunning else {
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
        hasAllDates = false
        var planned = LookupCount(done: 0, total: 0)
        let open = index.composers.map { composer -> (composer: WorkIndex.Composer, works: [WorkIndex.Work]) in
            let works = composer.works.filter { work in
                guard work.isTagged else { return false }
                planned.total += 1
                if needsLookUp(work) { return true }
                planned.done += 1
                return false
            }
            return (composer, works.sorted { rank(of: [$0]) < rank(of: [$1]) })
        }
        let onTime = open.filter { rank(of: $0.works) == 0 }
        let late = open.filter { rank(of: $0.works) > 0 }.sorted { rank(of: $0.works) < rank(of: $1.works) }
        progress = Progress(done: 0, total: planned.total - planned.done)
        // An empty library says nothing about its works. A library without a tagged work has none to look up.
        count = index.albums.isEmpty ? nil : planned
        let lookups = Task {
            await run {
                try await self.enrich(onTime)
                var answered = try await self.askWikidata()
                if !late.isEmpty {
                    try await self.enrich(late)
                    answered = try await self.askWikidata()
                }
                try Task.checkCancellation()
                // A queued pass has newer works.
                self.hasAllDates = answered && self.queued == nil
            }
        }
        passLookups = lookups
        await lookups.value
        passLookups = nil
        if let progress, progress.done > 0 { failuresInARow = 0 }
        progress = nil
        isPassRunning = false
        if let next = queued {
            queued = nil
            await pass(next)
            return
        }
        guard generation == self.generation else { return }
        if hasAllDates {
            failuresInARow = 0
            retry = nil
        } else {
            failuresInARow += 1
            retryLater(index)
        }
    }

    private func enrich(_ composers: [(composer: WorkIndex.Composer, works: [WorkIndex.Work])]) async throws {
        for (composer, works) in composers {
            progress?.composer = composer.name
            try await enrich(composer, works)
            save()
        }
        progress?.composer = nil
    }

    /// The place of works in a pass: zero keeps the order of the library. Works that keep failing go last, the ones
    /// with the fewest failures first, so that no work holds up the others.
    private func rank(of works: [WorkIndex.Work]) -> Int {
        let most = works.map { failures[$0.id, default: 0] }.max() ?? 0
        return most < Self.failuresInPlace ? 0 : most
    }

    /// The shortest wait is a minute. MusicBrainz counts requests over about a second, so the wait also ends every
    /// refusal for too many requests.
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
        failures = [:]
        count = nil
        hasAllDates = false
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

    /// Lists the composer's works when that costs fewer requests than a search for each work.
    /// The matches then come from the list, on the device.
    private func enrich(_ composer: WorkIndex.Composer, _ open: [WorkIndex.Work]) async throws {
        if !open.isEmpty { try await lookUpComposerID(composer.name, works: open) }
        var known: [String: MusicBrainz.Work] = [:]
        var complete = false
        if let id = cache.composerIDs[composer.name], open.count >= 2 {
            let first = try await listWorks(of: id, offset: 0)
            for work in first.works { known[work.id] = work }
            let pages = (first.total + MusicBrainz.pageSize - 1) / MusicBrainz.pageSize
            if first.total > 0, pages - 1 <= open.count {
                for page in 1..<max(pages, 1) {
                    for work in try await listWorks(of: id, offset: page * MusicBrainz.pageSize).works {
                        known[work.id] = work
                    }
                }
                complete = true
            }
        }
        for work in open {
            try await lookUp(work, in: known, complete: complete)
            progress?.done += 1
            count?.done += 1
        }
        try await lookUpComposerDates(composer.name, works: composer.works)
    }

    private func listWorks(of composerID: String, offset: Int) async throws -> (works: [MusicBrainz.Work], total: Int) {
        requests += 1
        return try await musicBrainz.works(composerID: composerID, offset: offset)
    }

    /// Looks up one work and counts its failures in a row.
    private func lookUp(_ work: WorkIndex.Work, in known: [String: MusicBrainz.Work], complete: Bool) async throws {
        do {
            try await ask(for: work, in: known, complete: complete)
            failures[work.id] = nil
        } catch {
            // A stop is no failure of the work.
            if !Task.isCancelled { failures[work.id, default: 0] += 1 }
            throw error
        }
    }

    /// `known` holds listed works of the composer. If `complete`, it holds all of them and no search is needed.
    private func ask(for work: WorkIndex.Work, in known: [String: MusicBrainz.Work], complete: Bool) async throws {
        if let id = musicBrainzID(of: work) {
            guard cache.works[id] == nil, !cache.unknownIDs.contains(id) else { return }
            if known[id] == nil { requests += 1 }
            if let facts = try await musicBrainz.work(id: id, known: known) {
                cache.works[id] = facts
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
            requests += 1
            found = try await musicBrainz.candidates(composer: work.composer, catalogue: catalogue)
            byCatalogue = true
        }
        // A restore can bring the listener's decision while the search runs. The decision wins.
        guard !cache.rejected.contains(work.id) else { return }
        guard cache.links[work.id] == nil else { return try await ask(for: work, in: known, complete: complete) }
        // Two works with the same words but no shared catalogue number are two works, not two spellings.
        let best = byCatalogue ? MusicBrainz.confident(found, for: work.title) : (found.count == 1 ? found.first : nil)
        if let best {
            cache.links[work.id] = best.id
            try await ask(for: work, in: known, complete: complete)
        } else if found.isEmpty {
            cache.unmatched.insert(work.id)
        } else {
            cache.candidates[work.id] = Array(found.prefix(5))
        }
    }

    /// The composer ID comes from a work of the composer, else from a search by name.
    private func lookUpComposerID(_ name: String, works: [WorkIndex.Work]) async throws {
        guard cache.composerIDs[name] == nil else { return }
        if let id = works.lazy.compactMap({ self.facts(of: $0)?.composerID }).first {
            cache.composerIDs[name] = id
            return
        }
        // A tagged work names the composer for certain; a name can be ambiguous.
        if let tagged = works.first(where: { Self.taggedID(of: $0) != nil }) {
            try await lookUp(tagged, in: [:], complete: false)
            if let id = facts(of: tagged)?.composerID {
                cache.composerIDs[name] = id
                return
            }
        }
        guard !cache.unknownComposers.contains(name), name != Song.unknownComposer else { return }
        requests += 1
        if let found = try await musicBrainz.composer(named: name) {
            cache.composerIDs[name] = found.id
            cache.composers[found.id] = found
        } else {
            cache.unknownComposers.insert(name)
        }
    }

    private func lookUpComposerDates(_ name: String, works: [WorkIndex.Work]) async throws {
        try await lookUpComposerID(name, works: works)
        guard let id = cache.composerIDs[name], cache.composers[id] == nil else { return }
        requests += 1
        if let found = try await musicBrainz.composer(id: id) { cache.composers[id] = found }
    }

    /// Asks Wikidata for the works that MusicBrainz has no date for, many works in one query. Returns false when a
    /// query got no answer.
    @discardableResult private func askWikidata() async throws -> Bool {
        var answered = true
        let undated = cache.works.values.filter { $0.composed == nil && !cache.askedWikidata.contains($0.id) }
            .map(\.id)
        for start in stride(from: 0, to: undated.count, by: Wikidata.batchSize) {
            try Task.checkCancellation()
            let batch = Array(undated[start..<min(start + Wikidata.batchSize, undated.count)])
            requests += 1
            // Wikidata only fills gaps, so its failure does not end the pass.
            guard let years = try? await wikidata.published(musicBrainzIDs: batch) else {
                answered = false
                continue
            }
            for key in cache.works.keys {
                guard let facts = cache.works[key], facts.composed == nil, let year = years[facts.id] else { continue }
                cache.works[key]?.composed = YearSpan(year)
                cache.works[key]?.source = .wikidata
            }
            cache.askedWikidata.formUnion(batch)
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
            if !Task.isCancelled { lastError = error.localizedDescription }
        }
    }

    /// Each write waits for the one before, so an older cache never overwrites a newer one.
    private func save() {
        let cache = cache
        let url = cacheURL
        saving = Task.detached { [previous = saving] in
            await previous?.value
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(cache).write(to: url, options: .atomic)
        }
    }

    func clear() {
        cache = Cache()
        try? FileManager.default.removeItem(at: cacheURL)
    }

    private static func taggedID(of work: WorkIndex.Work) -> String? {
        WorkKind.musicBrainz.value(in: work.id)
    }
}

extension Enrichment {
    /// UI tests pass MusicBrainz and Wikidata answers in KLASSIK_MUSICBRAINZ_STUB, so the screen walk does not
    /// depend on the network. Release builds always ask the services.
    static func forLaunch(library: Library, isConnectionGood: @escaping @MainActor @Sendable () -> Bool) -> Enrichment {
        #if DEBUG
            if let json = ProcessInfo.processInfo.environment["KLASSIK_MUSICBRAINZ_STUB"],
                let bodies = try? JSONDecoder().decode([String: String].self, from: Data(json.utf8))
            {
                let fetch: Web.Fetch = { request in
                    let body = request.url.flatMap { bodies[stubKey($0)] }
                    return .init(data: Data((body ?? "").utf8), status: body == nil ? 404 : 200)
                }
                // Real request pacing keeps background work observable while XCTest waits for the refresh control to settle.
                let paced = ProcessInfo.processInfo.arguments.contains("-paceLookups")
                // A pass that stands after its first request keeps the lookup line on the screen for the walk.
                let held = ProcessInfo.processInfo.arguments.contains("-holdLookups")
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
        /// "work/<id>", "artist/<id>", "work?<query>", "artist?<query>", "work?artist=<id>&offset=<n>", or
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
