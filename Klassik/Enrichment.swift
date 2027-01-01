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

    var cache = Cache()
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
    var activeSource: Source?
    var datesRunning: Bool { dates.isRunning }
    let dates = WorkDateLookup()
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
    var musicBrainzFailed = false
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

    var musicBrainz: MusicBrainz
    private var wikidata: Wikidata
    @ObservationIgnored var queue = WorkQueue()
    private let file: JSONFileWriter
    let isConnectionGood: @MainActor @Sendable () -> Bool
    /// The library as it is now, for a pass after a wait. Without it, that pass takes the works of the one before.
    private let currentIndex: (@MainActor @Sendable () -> WorkIndex)?
    private let sleep: @Sendable (Duration) async -> Void
    /// A pass started while another runs. It runs after that one, with the newer library.
    private var queued: WorkIndex?
    @ObservationIgnored private var queuedStart: Start = .automatic
    private var isPassRunning = false
    /// The requests of the pass that runs. They have a task of their own, so that `stop` ends them and no lookup that
    /// the listener asked for.
    @ObservationIgnored private var passLookups: Task<Void, Never>?
    /// Waits after a pass that left something open, then runs the next one.
    @ObservationIgnored private(set) var retry: Task<Void, Never>?
    /// The passes in a row that got no work settled before they failed.
    @ObservationIgnored var failuresInARow = 0
    /// Changes with each stop. A stopped pass starts no retry.
    @ObservationIgnored private(set) var generation = 0
    @TaskLocal private static var lookupGeneration: Int? = nil
    @ObservationIgnored var worksNeedConnection = false
    @ObservationIgnored private var datesNeedConnection = false
    private var retryNeedsConnection: Bool {
        (musicBrainzFailed || wikidataFailed) && (!musicBrainzFailed || worksNeedConnection)
            && (!wikidataFailed || datesNeedConnection)
    }
    @ObservationIgnored private var serviceRetryAt: Date?
    @ObservationIgnored private var dateUpdates: AsyncStream<DateUpdate>.Continuation?
    private let now: @Sendable () -> Date

    init(
        musicBrainz: MusicBrainz = MusicBrainz(), wikidata: Wikidata = Wikidata(),
        cacheURL: URL = .applicationSupportDirectory.appending(path: "enrichment.json"),
        isConnectionGood: @escaping @MainActor @Sendable () -> Bool = { true },
        currentIndex: (@MainActor @Sendable () -> WorkIndex)? = nil,
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.isConnectionGood = isConnectionGood
        self.currentIndex = currentIndex
        self.sleep = sleep
        self.now = now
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
        guard !Task.isCancelled, !retired,
            Self.lookupGeneration == nil || Self.lookupGeneration == generation
        else { return }
        let previous = source == .musicBrainz ? musicBrainzRetryAt : wikidataRetryAt
        if duration > .zero, previous == nil { recount() }
        let seconds = duration.components
        let date =
            duration > .zero
            ? now().addingTimeInterval(Double(seconds.seconds) + Double(seconds.attoseconds) / 1e18) : nil
        switch source {
        case .musicBrainz:
            musicBrainzRetryAt = date
            if duration > .seconds(3) { dateUpdates?.yield(.flush) }
        case .wikidata: wikidataRetryAt = date
        }
    }

    /// Counts each request where it goes out. The listener can choose Stay Offline while a request waits for its turn.
    private func willSend(to source: Source) throws {
        try check(Self.lookupGeneration ?? generation)
        guard isConnectionGood() else { throw URLError(.notConnectedToInternet) }
        switch source {
        case .musicBrainz: musicBrainzRequests += 1
        case .wikidata: wikidataRequests += 1
        }
    }

    func recount() {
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
    func publish() {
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
        guard !retired, !Task.isCancelled else { return }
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
        guard !retired, !Task.isCancelled else { return }
        if let id = cache.facts(of: work)?.id { dates.invalidate(id: id) }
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
        let generation = generation
        await run {
            while self.cache.needsLookUp(work) {
                try self.check(generation)
                try await self.ask(for: work, in: .unwanted)
            }
            try self.check(generation)
            let ids = self.facts(of: work).map { [$0.id] } ?? []
            do {
                try await self.askWikidata(ids: ids)
            } catch {
                try self.check(generation)
                self.wikidataFailed = true
                self.datesNeedConnection = Web.isConnectionFailure(error)
                throw error
            }
        }
        if generation == self.generation { retryIfNeeded() }
    }

    /// Asks again for every work and composer without a match, for example after many fixes in MusicBrainz.
    func lookUpMissingAgain(_ index: WorkIndex) async {
        guard !retired, !Task.isCancelled else { return }
        dates.invalidate()
        cache.unmatched = cache.rejected
        cache.unknownIDs = []
        cache.unknownComposers = []
        cache.askedWikidata = []
        await enrich(index)
    }

    // MARK: Lookup

    enum Start: Equatable { case requested, automatic }

    /// Looks up every tagged work that is open. Failed works remain open for the next pass.
    func enrich(_ index: WorkIndex, start: Start = .requested) async {
        guard !retired, !Task.isCancelled else { return }
        guard isConnectionGood() else {
            countedIndex = index
            recount()
            return
        }
        guard !isPassRunning else {
            countedIndex = index
            queued = index
            if start == .requested { queuedStart = start }
            recount()
            return
        }
        if start == .automatic, let deadline = serviceRetryAt, deadline > now() {
            countedIndex = index
            recount()
            if retry == nil { retryLater(index, remaining: deadline.timeIntervalSince(now())) }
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
        guard isConnectionGood() else { return }
        isPassRunning = true
        countedIndex = index
        recount()
        if queue.firstRows.isEmpty {
            queue.firstRows = LibraryPage.firstComposers(in: index).flatMap(\.works).map(\.id)
        }
        musicBrainzFailed = false
        wikidataFailed = false
        musicBrainzRetryAt = nil
        wikidataRetryAt = nil
        worksNeedConnection = false
        datesNeedConnection = false
        serviceRetryAt = nil
        let before = (count?.done ?? 0) + (wikidataCount?.done ?? 0)
        let lookups = Task {
            guard !Task.isCancelled, generation == self.generation else { return }
            await run {
                let (signals, updates) = AsyncStream<DateUpdate>.makeStream(bufferingPolicy: .bufferingNewest(1))
                self.dateUpdates = updates
                defer { self.dateUpdates = nil }
                async let dates = self.enrichDates(signals)
                if !self.dates.open(in: self.cache).isEmpty { updates.yield(.flush) }
                var failure: (any Error)?
                do {
                    try await self.enrichWorks(index, updates: updates)
                } catch {
                    failure = error
                }
                updates.finish()
                let dateFailure = await dates
                try Task.checkCancellation()
                if let failure { throw failure }
                if let dateFailure { throw dateFailure }
            }
        }
        passLookups = lookups
        await lookups.value
        passLookups = nil
        activeSource = nil
        isPassRunning = false
        if generation == self.generation {
            if hasAllDates || index.albums.isEmpty {
                failuresInARow = 0
                retry = nil
            } else {
                if (count?.done ?? 0) + (wikidataCount?.done ?? 0) > before { failuresInARow = 0 }
                failuresInARow += 1
                retryLater(index)
            }
        }
        if let next = queued {
            let start = queuedStart
            queued = nil
            queuedStart = .automatic
            await enrich(next, start: start)
        }
    }

    enum DateUpdate: Sendable { case full, flush }

    /// The dates already known to MusicBrainz can be checked while its next request waits.
    private func enrichDates(_ signals: AsyncStream<DateUpdate>) async -> (any Error)? {
        for await update in signals {
            do {
                try Task.checkCancellation()
                guard isConnectionGood() else { throw URLError(.notConnectedToInternet) }
                switch update {
                case .flush:
                    try await askWikidata()
                case .full:
                    while dates.open(in: cache).count >= Wikidata.batchSize {
                        let batch = dates.open(in: cache).sorted().prefix(Wikidata.batchSize)
                        try await askWikidata(ids: Array(batch))
                    }
                }
            } catch {
                if !Task.isCancelled, !(error is CancellationError) {
                    wikidataFailed = true
                    datesNeedConnection = Web.isConnectionFailure(error)
                }
                return error
            }
        }
        return nil
    }

    private func retryIfNeeded() {
        guard !retired, !isPassRunning, retry == nil, !hasAllDates,
            let index = currentIndex?() ?? countedIndex, !index.albums.isEmpty
        else { return }
        failuresInARow = max(1, failuresInARow)
        retryLater(index)
    }

    /// The first retry waits a minute, or longer when a source asked for it.
    private func retryLater(_ index: WorkIndex, remaining: TimeInterval? = nil) {
        let wait = Duration.seconds(remaining ?? Double(PersonSweep.backOffSeconds(afterFailures: failuresInARow)))
        let seconds = wait.components
        if !retryNeedsConnection {
            serviceRetryAt = now().addingTimeInterval(Double(seconds.seconds) + Double(seconds.attoseconds) / 1e18)
        }
        let pacers = [musicBrainz.pacer, wikidata.pacer]
        retry = Task { [weak self, sleep = self.sleep] in
            var longest = wait
            for pacer in pacers { longest = max(longest, await pacer.hold) }
            guard !Task.isCancelled, self != nil else { return }
            if let self {
                if !self.retryNeedsConnection {
                    let components = longest.components
                    self.serviceRetryAt = self.now().addingTimeInterval(
                        Double(components.seconds) + Double(components.attoseconds) / 1e18)
                }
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
        passLookups?.cancel()
        queued = nil
        queuedStart = .automatic
        generation += 1
        dates.invalidate()
        if serviceRetryAt == nil {
            if retryNeedsConnection { failuresInARow = 0 }
            retry?.cancel()
            retry = nil
            musicBrainzRetryAt = nil
            wikidataRetryAt = nil
        }
    }

    /// Ends the pass, the one that waits behind it and the wait for the next one, and forgets the counts. No further
    /// request goes out for these works. The next `enrich` starts after the last answer is in.
    func stop() {
        passLookups?.cancel()
        queued = nil
        queuedStart = .automatic
        lastError = nil
        countedIndex = nil
        activeSource = nil
        musicBrainzFailed = false
        wikidataFailed = false
        musicBrainzRetryAt = nil
        wikidataRetryAt = nil
        queue.clear()
        dates.invalidate()
        serviceRetryAt = nil
        recount()
        generation += 1
        failuresInARow = 0
        retry?.cancel()
        retry = nil
    }

    private func askWikidata(ids: [String]? = nil) async throws {
        let generation = generation
        try await dates.ask(
            ids: ids, service: wikidata, cache: { self.cache },
            apply: { batch, years in
                try self.check(generation)
                self.cache.applyDates(years, asked: batch)
                self.recount()
                self.publish()
            })
        try check(generation)
        recount()
    }

    func check(_ generation: Int) throws {
        try Task.checkCancellation()
        guard !retired, generation == self.generation else { throw CancellationError() }
    }

    private func run(_ body: @MainActor () async throws -> Void) async {
        guard !retired else { return }
        let generation = generation
        guard !Task.isCancelled else { return }
        running += 1
        defer {
            running -= 1
            if generation == self.generation {
                recount()
                save()
            }
        }
        do {
            try await Self.$lookupGeneration.withValue(generation) { try await body() }
            try check(generation)
            lastError = nil
        } catch {
            if !Task.isCancelled, generation == self.generation, !(error is CancellationError) {
                lastError = Web.lookupErrorText(error)
            }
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
        stop()
        cache = Cache()
        recount()
        file.remove()
    }
}
