import Foundation
import Observation

/// Composition dates and MusicBrainz links for the works of the library.
/// Tags are the truth: this only fills gaps. Facts are cached by MusicBrainz ID and fetched once.
@MainActor @Observable
final class Enrichment {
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
    private(set) var datesRunning = false
    private(set) var musicBrainzRetryAt: Date?
    private(set) var wikidataRetryAt: Date?
    var progress: Progress? {
        guard let source = activeSource ?? (datesRunning ? .wikidata : nil),
            let value = source == .musicBrainz ? count : wikidataCount
        else { return nil }
        return Progress(done: value.done, total: value.total, source: source)
    }
    /// The library of the counts.
    private var countedIndex: WorkIndex?
    /// Both sources count every tagged work in the library. Untagged albums have no work to look up.
    /// The counts are stored, because a view reads them often and each count walks the library.
    private(set) var count: LookupCount?
    private(set) var wikidataCount: LookupCount?
    @ObservationIgnored private var countedAt = ContinuousClock.now
    @ObservationIgnored private var savedAt = ContinuousClock.now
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

    func serviceWait(for source: Source) -> String? {
        let until = source == .musicBrainz ? musicBrainzRetryAt : wikidataRetryAt
        let failed = source == .musicBrainz ? musicBrainzFailed : wikidataFailed
        return until.map { LookupStatus.retryText(source: source, failed: failed, until: $0) }
    }

    var serviceWaits: [String] {
        [serviceWait(for: .musicBrainz), serviceWait(for: .wikidata)].compactMap { $0 }
    }

    private var musicBrainz: MusicBrainz
    private var wikidata: Wikidata
    @ObservationIgnored private var queue = WorkQueue()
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
    @ObservationIgnored private var connectionWasLost = false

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
            try await self?.willSend(to: .musicBrainz)
            return try await musicFetch(request)
        }
        let dateFetch = wikidata.fetch
        self.musicBrainz.onHold = { [weak self] duration in
            await self?.held(.musicBrainz, for: duration)
        }
        self.wikidata.onHold = { [weak self] duration in
            await self?.held(.wikidata, for: duration)
        }
        self.wikidata.fetch = { [weak self] request in
            try await self?.willSend(to: .wikidata)
            return try await dateFetch(request)
        }
    }

    private func held(_ source: Source, for duration: Duration) {
        guard !Task.isCancelled, !retired else { return }
        let previous = source == .musicBrainz ? musicBrainzRetryAt : wikidataRetryAt
        if duration > .zero, previous == nil { recount() }
        let seconds = duration.components
        let date =
            duration > .zero
            ? Date.now.addingTimeInterval(Double(seconds.seconds) + Double(seconds.attoseconds) / 1e18) : nil
        switch source {
        case .musicBrainz: musicBrainzRetryAt = date
        case .wikidata: wikidataRetryAt = date
        }
    }

    /// Counts each request where it goes out. The listener can choose Stay Offline while a request waits for its turn.
    private func willSend(to source: Source) throws {
        guard !retired else { throw CancellationError() }
        try Task.checkCancellation()
        guard isConnectionGood() else { throw URLError(.notConnectedToInternet) }
        switch source {
        case .musicBrainz: musicBrainzRequests += 1
        case .wikidata: wikidataRequests += 1
        }
    }

    private func recount() {
        countedAt = .now
        var works = LookupCount(done: 0, total: 0)
        var dates = 0
        let cache = cache
        for composer in countedIndex?.composers ?? [] {
            for work in composer.works where work.isTagged {
                works.total += 1
                guard !cache.needsLookUp(work) else { continue }
                works.done += 1
                // A work without facts has no date to ask for.
                if let facts = cache.facts(of: work), cache.isUndated(facts) { continue }
                dates += 1
            }
        }
        // An empty library says nothing about its works.
        let isCounted = countedIndex?.albums.isEmpty == false
        count = isCounted ? works : nil
        wikidataCount = isCounted ? LookupCount(done: dates, total: works.total) : nil
    }

    /// Works that settle together share one walk over the library, and one write of the file.
    private func publish() {
        if countedAt.duration(to: .now) > .milliseconds(500) { recount() }
        if savedAt.duration(to: .now) > .seconds(5) { save() }
    }

    func prefer(work id: String) { queue.open(id) }

    func preferPlayingWork(_ id: String?) { queue.play(id) }

    func preferLibraryWorks(_ ids: [String]) { queue.firstRows = ids }

    // MARK: Reading

    func link(of work: WorkIndex.Work) -> Link { cache.link(of: work) }

    func facts(of work: WorkIndex.Work) -> WorkFacts? { cache.facts(of: work) }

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
        cache.accept(candidate.id, for: work.id)
        save()
        await lookUp(work)
    }

    func reject(_ work: WorkIndex.Work) {
        cache.turnDown(work.id)
        recount()
        save()
    }

    /// Takes the decisions of a backup. The next pass loads the facts of the works.
    func restore(_ decisions: [Backup.Decisions.WorkDecision]) {
        for decision in decisions {
            switch decision.musicBrainz {
            case .item(let id): cache.accept(id, for: decision.key)
            case .noMatch: cache.turnDown(decision.key)
            }
        }
        recount()
        save()
    }

    /// Forgets what Klassik knows about the work and asks again, for example after a fix in MusicBrainz.
    /// A match the listener confirmed stays.
    func lookUpAgain(_ work: WorkIndex.Work) async {
        cache.forget(work)
        // Without the list, this work would become unmatched and nobody asked.
        if cache.onlyListMatches(work), let index = currentIndex?() ?? countedIndex {
            prefer(work: work.id)
            await enrich(index)
        } else {
            await lookUp(work)
        }
    }

    private func lookUp(_ work: WorkIndex.Work) async {
        await run {
            while self.cache.needsLookUp(work) { try await self.ask(for: work, in: .unwanted) }
            let ids = self.facts(of: work).map { [$0.id] } ?? []
            guard try await self.askWikidata(ids: ids) else {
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
        guard !retired else { return }
        guard isConnectionGood() else {
            countedIndex = index
            recount()
            return
        }
        guard !isPassRunning else {
            countedIndex = index
            queued = index
            recount()
            return
        }
        // This pass takes the place of the one that waits.
        retry?.cancel()
        retry = nil
        await pass(index)
    }

    private func pass(_ index: WorkIndex) async {
        guard !retired else { return }
        let generation = generation
        isPassRunning = true
        if connectionWasLost {
            connectionWasLost = false
            await musicBrainz.pacer.connectionReturned()
            await wikidata.pacer.connectionReturned()
        }
        guard generation == self.generation, isConnectionGood() else {
            isPassRunning = false
            if let next = queued {
                queued = nil
                await pass(next)
            }
            return
        }
        countedIndex = index
        recount()
        if queue.firstRows.isEmpty {
            queue.firstRows = LibraryPage.firstComposers(in: index).flatMap(\.works).map(\.id)
        }
        musicBrainzFailed = false
        wikidataFailed = false
        musicBrainzRetryAt = nil
        wikidataRetryAt = nil
        let before = (count?.done ?? 0) + (wikidataCount?.done ?? 0)
        let lookups = Task {
            await run {
                let (signals, updates) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
                async let dates = self.enrichDates(signals)
                updates.yield(())
                var failure: (any Error)?
                do {
                    try await self.enrichWorks(index, updates: updates)
                } catch {
                    failure = error
                }
                updates.finish()
                let datesOK = await dates
                try Task.checkCancellation()
                if let failure { throw failure }
                if !datesOK { throw Web.Failure.http(503) }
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

    /// What the pass does in one turn. A turn sends the requests of one work or of one page, so that a work that the
    /// listener opens waits for one turn only.
    private enum Turn {
        /// The composer ID or the next page of the composer's list.
        case list
        case work(WorkIndex.Work)
        /// The list failed, and nothing else can match the work.
        case later
    }

    private func enrichWorks(_ index: WorkIndex, updates: AsyncStream<Void>.Continuation) async throws {
        queue.start(index, failedPasses: failuresInARow) { cache.needsLookUp($0) }
        let raw = MusicBrainz.WorkCache()
        var failure: (any Error)?
        while let next = queue.next(where: { cache.needsLookUp($0) }) {
            // Works that a list settles send nothing. The screen gets its turn between them.
            await Task.yield()
            try Task.checkCancellation()
            guard isConnectionGood() else {
                musicBrainzFailed = true
                failure = URLError(.notConnectedToInternet)
                break
            }
            if activeSource != .musicBrainz { activeSource = .musicBrainz }
            let turn = self.turn(for: next, in: index)
            let sent = musicBrainzRequests
            do {
                switch turn {
                case .list: try await readList(of: next.composer, raw: raw)
                case .work(let work):
                    try await lookUp(work, raw: raw)
                    if let facts = facts(of: work), cache.isUndated(facts) { updates.yield(()) }
                case .later: queue.putOff(next)
                }
                if musicBrainzRequests > sent {
                    queue.answered()
                    musicBrainzFailed = false
                }
            } catch {
                try Task.checkCancellation()
                musicBrainzFailed = true
                failure = error
                guard goesOn(after: turn, of: next) else { break }
            }
            publish()
        }
        try Task.checkCancellation()
        recount()
        if let count, count.done == count.total {
            musicBrainzFailed = false
            failure = nil
        } else if failure != nil {
            musicBrainzFailed = true
        }
        activeSource = nil
        updates.yield(())
        if let failure { throw failure }
    }

    /// The dates already known to MusicBrainz can be checked while its next request waits.
    private func enrichDates(_ signals: AsyncStream<Void>) async -> Bool {
        for await _ in signals {
            guard !Task.isCancelled, isConnectionGood() else { return false }
            do {
                guard try await askWikidata() else {
                    wikidataFailed = true
                    return false
                }
            } catch {
                return false
            }
        }
        return true
    }

    private func turn(for work: WorkIndex.Work, in index: WorkIndex) -> Turn {
        let composer = work.composer
        let needsList = cache.onlyListMatches(work)
        let composerID = knownComposerID(composer, in: index)
        // A tagged work names its composer. A work that the listener wants does not wait for a list.
        let goesAlone =
            queue.isLastRound || queue.isUrgent(work) || (composerID == nil && cache.musicBrainzID(of: work) != nil)
        let cache = cache
        if needsList || !goesAlone,
            queue.wantsList(
                of: composer, needsIt: { cache.onlyListMatches($0) },
                searchCost: { cache.musicBrainzID(of: $0) == nil && !cache.onlyListMatches($0) ? 2 : 1 })
        {
            if composerID != nil { return .list }
            // A name can be ambiguous, so the tagged works go before the name search (ADR 0011).
            let isTagged = { (other: WorkIndex.Work) in
                self.cache.musicBrainzID(of: other) != nil && self.cache.needsLookUp(other)
            }
            if let tagged = queue.first(of: composer, where: isTagged) { return .work(tagged) }
            guard index.composer(named: composer)?.works.contains(where: isTagged) == true else { return .list }
            // A tagged work failed, so the composer is not known yet.
            queue.failList(of: composer)
        }
        return needsList && queue.list(of: composer).isFailed ? .later : .work(work)
    }

    /// Notes the failure of a turn. Returns false when the pass must end.
    private func goesOn(after turn: Turn, of next: WorkIndex.Work) -> Bool {
        switch turn {
        case .list:
            queue.failList(of: next.composer)
            return queue.fail(cache.onlyListMatches(next) ? next : nil)
        case .work(let work): return queue.fail(work)
        case .later: return true
        }
    }

    private func lookUp(_ work: WorkIndex.Work, raw: MusicBrainz.WorkCache) async throws {
        try await ask(for: work, in: queue.list(of: work.composer), raw: raw)
    }

    private func retryIfNeeded() {
        guard !retired, !isPassRunning, retry == nil, !hasAllDates,
            let index = currentIndex?() ?? countedIndex, !index.albums.isEmpty
        else { return }
        failuresInARow = max(1, failuresInARow)
        retryLater(index)
    }

    /// The first retry waits a minute, or longer when a source asked for it.
    private func retryLater(_ index: WorkIndex) {
        let wait = Duration.seconds(PersonSweep.backOffSeconds(afterFailures: failuresInARow))
        let pacers = [musicBrainz.pacer, wikidata.pacer]
        retry = Task { [weak self, sleep = self.sleep] in
            var longest = wait
            for pacer in pacers { longest = max(longest, await pacer.hold) }
            if let self {
                if self.musicBrainzFailed { self.held(.musicBrainz, for: longest) }
                if self.wikidataFailed { self.held(.wikidata, for: longest) }
            }
            await sleep(longest)
            // Without a connection no request goes out, and the wait does not grow.
            while !Task.isCancelled, self?.isConnectionGood() == false {
                await sleep(PersonSweep.connectionCheck)
            }
            guard !Task.isCancelled, let self else { return }
            // An edit of the classical filter during the wait can keep works out.
            await self.pass(self.currentIndex?() ?? index)
        }
    }

    /// Cancel waits that belonged to a connection that is no longer available.
    func connectionLost() {
        connectionWasLost = true
        passLookups?.cancel()
        queued = nil
        generation += 1
        failuresInARow = 0
        retry?.cancel()
        retry = nil
        musicBrainzRetryAt = nil
        wikidataRetryAt = nil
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
        musicBrainzRetryAt = nil
        wikidataRetryAt = nil
        queue.clear()
        recount()
        generation += 1
        failuresInARow = 0
        retry?.cancel()
        retry = nil
    }

    /// Reads the composer ID, then one page for each turn.
    private func readList(of composer: String, raw: MusicBrainz.WorkCache) async throws {
        guard let id = cache.composerIDs[composer] else {
            guard composer != Song.unknownComposer, !cache.unknownComposers.contains(composer) else {
                queue.skipList(of: composer)
                return
            }
            if let id = try await musicBrainz.composerID(named: composer) {
                cache.composerIDs[composer] = id
            } else {
                cache.unknownComposers.insert(composer)
            }
            return
        }
        let page = try await musicBrainz.works(composerID: id, offset: queue.offset(of: composer))
        try Task.checkCancellation()
        queue.add(page, to: composer)
        await raw.add(queue.list(of: composer).known)
    }

    /// The composer ID that a settled work gives.
    private func knownComposerID(_ name: String, in index: WorkIndex) -> String? {
        if let id = cache.composerIDs[name] { return id }
        let works = index.composer(named: name)?.works ?? []
        guard let id = works.lazy.compactMap({ self.facts(of: $0)?.composerID }).first else { return nil }
        cache.composerIDs[name] = id
        return id
    }

    /// One step for one work: a search for its ID, or its facts by the ID.
    private func ask(
        for work: WorkIndex.Work, in list: WorkQueue.List, raw: MusicBrainz.WorkCache? = nil
    ) async throws {
        let known = list.known
        if let id = cache.musicBrainzID(of: work) {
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
                // The first composer relation can name another person, so a later work does not change the ID.
                if cache.composerIDs[work.composer] == nil { cache.composerIDs[work.composer] = facts.composerID }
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
        // A whole list needs no search.
        if found.isEmpty, !list.isWhole, let catalogue = CatalogueNumber.find(in: work.title) {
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

    /// Asks Wikidata for the works that MusicBrainz has no date for, many works in one query. Returns false when a
    /// query got no answer. The other queries then wait too, because Wikidata has a problem.
    @discardableResult private func askWikidata(ids: [String]? = nil) async throws -> Bool {
        var open = Set(cache.works.values.filter { cache.isUndated($0) }.map(\.id))
        if let ids { open.formIntersection(ids) }
        guard !open.isEmpty else { return true }
        let undated = open.sorted()
        try Task.checkCancellation()
        datesRunning = true
        defer {
            datesRunning = false
            recount()
        }
        for start in stride(from: 0, to: undated.count, by: Wikidata.batchSize) {
            let batch = Array(undated[start..<min(start + Wikidata.batchSize, undated.count)])
            let years: [String: Int]
            do {
                years = try await wikidata.published(musicBrainzIDs: batch)
            } catch {
                try Task.checkCancellation()
                return false
            }
            try Task.checkCancellation()
            for key in cache.works.keys {
                guard let facts = cache.works[key], facts.composed == nil, let year = years[facts.id] else { continue }
                cache.works[key]?.composed = YearSpan(year)
                cache.works[key]?.source = .wikidata
            }
            cache.askedWikidata.formUnion(batch)
            publish()
        }
        return true
    }

    private func run(_ body: @MainActor () async throws -> Void) async {
        guard !retired else { return }
        running += 1
        defer {
            running -= 1
            recount()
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
    private func save() {
        savedAt = .now
        file.write(cache)
    }

    private var retired = false

    func retire() async {
        retired = true
        let running = passLookups
        stop()
        await file.retire()
        await running?.value
    }

    func clear() {
        cache = Cache()
        recount()
        file.remove()
    }
}
