import Foundation
import Observation

/// How the download of a found picture ended.
enum PictureKeep: Equatable, Sendable {
    case kept
    /// The source has no usable picture for sure.
    case missing
    /// No answer, a fault of the source or of the device. A later try can work.
    case failed
}

/// Looks up every composer and performer of the library on Wikidata, in the background, and asks again for
/// facts that can change (ADR 0042). The saved state lives in `PersonFactsStore.Cache.checked`.
@MainActor @Observable
final class PersonSweep {
    enum PauseReason: Equatable, Sendable {
        case connection
        case slowDown(until: Date)
    }

    enum State: Equatable, Sendable {
        case idle
        case running(done: Int, total: Int)
        case paused(PauseReason)
        case upToDate
    }

    /// Keeps a found picture on the device, given the picture that the person had before the lookup.
    typealias KeepPicture = @MainActor @Sendable (PersonPortrait, PersonPortrait?) async -> PictureKeep

    /// How long facts stay fresh, in days. A living person can change; a dead one rarely does.
    static let livingDays = 30
    static let deadDays = 365
    /// A person that Wikidata does not know may get an item later.
    static let unknownDays = 90
    /// Each due time moves by a random amount up to this many days, so that a library does not fall due at once.
    nonisolated static let jitterDays = 10.0
    /// A pass tries one person at most this many times. Then the person waits for its next due time.
    static let triesPerPass = 2
    /// A picture that Commons did not answer in any try of a pass waits this long after the first such pass, then
    /// twice as long after each next one, at most `pictureWaitMaxHours`. The first wait is short,
    /// because a short loss of the connection can fail both tries of a pass.
    static let pictureWaitHours = 1.0
    static let pictureWaitMaxHours = 24.0
    /// How long a pass without a suitable connection waits before it looks again.
    nonisolated static let connectionCheck = Duration.seconds(30)
    /// Page views that Wikimedia did not answer make the person due again after this many days, not after the
    /// interval of the facts, so that Best known does not sort the person too low for a month or a year.
    static let pageViewsWaitDays = 1.0
    /// The most shown performers that the pass keeps in front. A long scroll through the performers adds more.
    static let shownLimit = 100

    private(set) var state = State.idle
    /// The persons that have no check yet, and the persons whose check is due.
    private(set) var newCount = 0
    private(set) var dueCount = 0
    /// How far the first check of each kind of person is, with their pictures, for the lookup line. A person whose
    /// tries all failed counts as done, because a later pass asks again.
    private(set) var counts: [Person.Kind: LookupCount] = [:]
    /// The persons that `counts` holds as not done.
    @ObservationIgnored private var open: Set<Person> = []
    /// Persons whose picture the source does not have. Each pass asks again, but no count waits for them.
    @ObservationIgnored private var withoutPicture: Set<Person> = []
    /// How many persons of each kind the running pass still has to settle. Nil before its plan.
    private var remaining: [Person.Kind: Int]?
    /// The persons that the running pass was given, at its start or later.
    @ObservationIgnored private var given: Set<Person> = []
    /// Persons that a sync added and that the running pass has not taken into its queue yet.
    private var arriving: [Person] = []
    /// How many pictures of each kind wait or load beside the pass.
    private var loadingPictures: [Person.Kind: Int] = [:]

    private let store: PersonFactsStore
    private let isConnectionGood: @MainActor @Sendable () -> Bool
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async -> Void
    private let jitter: @Sendable () -> Double
    private let keepPicture: KeepPicture
    private let hasPicture: @MainActor @Sendable (PersonPortrait) async -> Bool
    private var task: Task<Void, Never>?
    @ObservationIgnored private var stopping: Task<Void, Never>?
    /// Two picture workers run beside the facts. One slow file must leave the other worker free.
    @ObservationIgnored private var pictureWork: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var pictureQueue: [(Person, PersonFactsStore.PictureWork)] = []
    @ObservationIgnored private var activePictures: Set<Person> = []
    @ObservationIgnored private var pictureID = UUID()
    /// Performers that a page shows and that have no saved check, the latest page first.
    @ObservationIgnored private(set) var shown: [Person] = []

    init(
        store: PersonFactsStore, isConnectionGood: @escaping @MainActor @Sendable () -> Bool = { true },
        now: @escaping @Sendable () -> Date = { .now },
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        jitter: @escaping @Sendable () -> Double = {
            Double.random(in: -PersonSweep.jitterDays...PersonSweep.jitterDays)
        },
        pictures: @escaping KeepPicture = { _, _ in .kept },
        hasPicture: @escaping @MainActor @Sendable (PersonPortrait) async -> Bool = { _ in true }
    ) {
        self.store = store
        self.isConnectionGood = isConnectionGood
        self.now = now
        self.sleep = sleep
        self.jitter = jitter
        keepPicture = pictures
        self.hasPicture = hasPicture
    }

    // MARK: Plan

    /// The persons of the library, composers first, in library order. The composers of the first row of Onboarding
    /// come before all others, so that the row gets its pictures first. The lookup reads the name only, so the
    /// pass needs nothing from the MusicBrainz pass and runs beside it.
    static func people(of index: WorkIndex) -> [Person] {
        let first = LibraryPage.firstComposers(in: index).map(\.name)
        let others = index.composers.map(\.name).filter { $0 != Song.unknownComposer && !first.contains($0) }
        return (first + others).map { Person.composer($0) } + index.performers.map { Person.performer($0.name) }
    }

    /// The days after which the person is due again.
    func interval(of person: Person) -> Int {
        guard let facts = store.facts(of: person) else { return Self.unknownDays }
        return facts.died == nil ? Self.livingDays : Self.deadDays
    }

    struct Plan {
        /// The persons to look up: new ones in library order, and due ones with the longest wait first.
        var new: [Person] = []
        var due: [Person] = []
        /// The persons whose first check or picture is open, whether or not this pass asks for them.
        var open: Set<Person> = []
        var counts: [Person.Kind: LookupCount] = [
            .composer: LookupCount(done: 0, total: 0), .performer: LookupCount(done: 0, total: 0),
        ]
    }

    /// Reads the people once, for the pass, for Settings and for the lookup line.
    func plan(_ people: [Person]) -> Plan {
        let current = now()
        var found = Plan()
        var new: [Person] = []
        var due: [(person: Person, overdue: TimeInterval)] = []
        for person in people {
            found.counts[person.kind]?.total += 1
            if isOpen(person) { found.open.insert(person) } else { found.counts[person.kind]?.done += 1 }
            // A picture that Commons did not answer goes first after its short wait, whatever the check says.
            if missesPicture(person) {
                if let wait = store.cache.pictureWait[person.key], wait > current { continue }
                if store.cache.checked[person.key] == nil {
                    new.append(person)
                } else {
                    due.append((person, .greatestFiniteMagnitude))
                }
                continue
            }
            guard let last = store.cache.checked[person.key] else {
                // A person that failed in an earlier pass waits for the due time that the pass saved.
                if let due = store.cache.due[person.key], due > current { continue }
                new.append(person)
                continue
            }
            let expires = store.cache.due[person.key] ?? last.addingTimeInterval(Double(interval(of: person)) * 86_400)
            if expires <= current { due.append((person, current.timeIntervalSince(expires))) }
        }
        found.new = new
        found.due = due.sorted { $0.overdue > $1.overdue }.map(\.person)
        return found
    }

    /// True until the person has a first check and their picture. A person that failed every try has a due time.
    private func isOpen(_ person: Person) -> Bool {
        if store.cache.checked[person.key] == nil, store.cache.due[person.key] == nil { return true }
        if missesPicture(person) { return true }
        return store.cache.picturePending[person.key] != nil && !withoutPicture.contains(person)
    }

    /// The order of a pass: all composers before all performers, new ones before due ones in each group.
    func order(_ people: [Person]) -> [Person] {
        Self.order(plan(people))
    }

    private nonisolated static func order(_ found: Plan) -> [Person] {
        let all = found.new + found.due
        return all.filter { $0.kind == .composer } + all.filter { $0.kind == .performer }
    }

    /// Puts the performers of a page in front of the pass, when they were never looked up.
    func prefer(performers tags: [String]) {
        var seen: Set<Person> = []
        let fresh = tags.map { Person.performer($0) }.filter {
            store.cache.checked[$0.key] == nil && seen.insert($0).inserted
        }
        guard !fresh.isEmpty else { return }
        shown = Array((fresh + shown.filter { !seen.contains($0) }).prefix(Self.shownLimit))
    }

    /// Marks the people whose saved texts are of another language than the app asks for. iOS restarts the app when
    /// its language changes in Settings, so no run sees that change, and each pass starts with this.
    func invalidateStaleTexts() {
        store.invalidateTexts()
    }

    /// Counts what waits, for Settings and the lookup line.
    func measure(_ people: [Person]) {
        let found = plan(people)
        open = found.open
        counts = found.counts
        show(found)
    }

    private func show(_ found: Plan) {
        newCount = found.new.count
        dueCount = found.due.count
        if case .running = state { return }
        if case .paused = state { return }
        state = found.new.isEmpty && found.due.isEmpty ? .upToDate : .idle
    }

    /// Counts the person as done when nothing of them is open any more.
    private func close(_ person: Person) {
        guard !isOpen(person), open.remove(person) != nil else { return }
        counts[person.kind]?.done += 1
    }

    /// The picture of a counted person is no longer on the device.
    private func reopen(_ person: Person) {
        guard counts[person.kind] != nil, open.insert(person).inserted else { return }
        counts[person.kind]?.done -= 1
    }

    /// Another account has other people, and an empty library says nothing about its people.
    func forgetCounts() {
        open = []
        counts = [:]
    }

    // MARK: Run

    var isRunning: Bool { task != nil }

    /// True while the pass still has persons of this kind or their pictures load. Before its plan a pass can have
    /// both kinds.
    func isWorking(on kind: Person.Kind) -> Bool {
        if loadingPictures[kind, default: 0] > 0 || arriving.contains(where: { $0.kind == kind }) { return true }
        guard isRunning else { return false }
        return remaining.map { $0[kind, default: 0] > 0 } ?? true
    }

    private var retired = false
    @ObservationIgnored private var lastPeople: [Person] = []
    @ObservationIgnored private var expiredPeople: [Person]?

    /// Counts the persons and starts a pass over them. A pass that runs already keeps going and takes in the persons
    /// that it does not know.
    func start(_ people: [Person]) {
        guard !retired else { return }
        lastPeople = people
        expiredPeople = nil
        measure(people)
        guard task == nil else {
            arriving += people.filter { given.insert($0).inserted }
            return
        }
        given = Set(people)
        arriving = []
        remaining = nil
        let stopped = stopping
        task = Task { [weak self] in
            await stopped?.value
            guard !Task.isCancelled else { return }
            await self?.run(people)
            // A stopped pass has given its place away already.
            guard !Task.isCancelled else { return }
            self?.task = nil
        }
    }

    /// Returns when the pass and its picture downloads have ended. A cancelled caller does not wait for a pass that
    /// started after its own.
    func finish() async {
        await stopping?.value
        guard retired || !Task.isCancelled else { return }
        await task?.value
        guard retired || !Task.isCancelled else { return }
        for worker in pictureWork.values { await worker.value }
    }

    func retire() async {
        retired = true
        stop()
        await finish()
    }

    /// Keeps the prepared names, so that the return does not need to walk the work index. A second expiry before the
    /// return keeps them too. Without names, the return starts nothing.
    func expireBackgroundPass() {
        let people = lastPeople.isEmpty ? expiredPeople : lastPeople
        stop()
        expiredPeople = people
    }

    func resumeAfterBackgroundExpiry() {
        guard let people = expiredPeople else { return }
        start(people)
    }

    /// Stops the pass. The persons that it settled stay settled.
    func stop() {
        lastPeople = []
        expiredPeople = nil
        let pass = task
        let pictures = Array(pictureWork.values)
        let previous = stopping
        pass?.cancel()
        for picture in pictures { picture.cancel() }
        stopping = Task {
            await previous?.value
            await pass?.value
            for worker in pictures { await worker.value }
        }
        pictureWork = [:]
        pictureQueue = []
        activePictures = []
        loadingPictures = [:]
        pictureID = UUID()
        task = nil
        arriving = []
        state = .idle
    }

    /// The persons of a running pass in the order of their lookups.
    private struct Queue {
        var people: [Person] = []
        /// The place of the next person.
        var next = 0
        /// The persons without a saved check.
        var new: Set<Person> = []
        /// How many persons the pass has to settle. A second try counts once.
        var total = 0

        var waiting: ArraySlice<Person> { people[next...] }

        /// The place after the last waiting composer. Composers go before every waiting performer.
        private var composersEnd: Int { waiting.lastIndex { $0.kind == .composer }.map { $0 + 1 } ?? next }

        /// Puts a failed person behind the others of their kind.
        mutating func retry(_ person: Person) {
            people.insert(person, at: person.kind == .composer ? composersEnd : people.endIndex)
        }

        mutating func add(_ found: Plan) {
            let jobs = PersonSweep.order(found)
            people.insert(contentsOf: jobs.filter { $0.kind == .composer }, at: composersEnd)
            people += jobs.filter { $0.kind == .performer }
            new.formUnion(found.new)
            total += jobs.count
        }
    }

    /// How one lookup of a pass ended.
    private struct Lookup: Sendable {
        let person: Person
        /// False when a request failed.
        let settled: Bool
    }

    private func add(_ people: [Person], to queue: inout Queue) {
        let found = plan(people)
        queue.add(found)
        for person in found.new + found.due { remaining?[person.kind, default: 0] += 1 }
        let new = queue.new
        newCount = queue.waiting.count { new.contains($0) }
        dueCount = queue.waiting.count - newCount
    }

    /// Puts the persons that came during the pass into its queue.
    private func takeArrivals(into queue: inout Queue, all: inout [Person]) async {
        while !Task.isCancelled, !arriving.isEmpty {
            let batch = arriving
            await loadMissingPictures(of: batch)
            // A stopped pass must leave the arrivals of the next one alone.
            guard !Task.isCancelled else { return }
            arriving.removeFirst(batch.count)
            all += batch
            add(batch, to: &queue)
        }
    }

    /// Queues the picture of each looked-up person that the device does not hold.
    private func loadMissingPictures(of people: [Person]) async {
        for person in people {
            guard !Task.isCancelled else { return }
            if let found = portrait(of: person) {
                let kept = await hasPicture(found)
                if store.cache.picturePending[person.key] == nil, !kept {
                    store.queuePicture(person.key, portrait: found, old: nil)
                    reopen(person)
                }
            }
            if let work = store.cache.picturePending[person.key] { queuePicture(of: person, work: work) }
        }
    }

    /// Runs a pass to its end, and returns when it ends or is stopped.
    /// A failed person goes behind the others of their kind, so that one failure does not hold up the rest.
    func run(_ people: [Person]) async {
        await loadMissingPictures(of: people)
        guard !Task.isCancelled else { return }
        var all = people
        var queue = Queue()
        remaining = [:]
        add(people, to: &queue)
        var tries: [Person: Int] = [:]
        var failuresInARow = 0
        var pausesInARow = 0
        var done = 0
        await withTaskGroup(of: Lookup.self) { group in
            var active = 0
            var startedComposers = 0
            while !Task.isCancelled {
                await takeArrivals(into: &queue, all: &all)
                if active == 0 {
                    guard !queue.waiting.isEmpty, await waitForConnection() else { break }
                    await takeArrivals(into: &queue, all: &all)
                }
                if let front = shownIndex(in: queue, tries: tries), front != queue.next {
                    let moved = queue.people.remove(at: front)
                    queue.people.insert(moved, at: queue.next)
                }
                // Two failures in a row point to a service problem. Then the running lookups end, and after the pause
                // one lookup tests the service.
                while let person = queue.waiting.first, failuresInARow < 2 || active == 0, isConnectionGood() {
                    // The first row needs its portraits quickly. Then the pass sends less beside the pages.
                    let limit =
                        person.kind == .composer && tries[person] == nil
                        ? (startedComposers < LibraryPage.firstComposerCount ? 3 : 2) : 1
                    guard active < limit else { break }
                    queue.next += 1
                    active += 1
                    if person.kind == .composer { startedComposers += 1 }
                    state = .running(done: done, total: queue.total)
                    // `@MainActor in` here stops the build: the isolation checker of Swift 6 cannot check such a child task
                    // (swiftlang/swift#83642). `settle` runs on the main actor by its own isolation.
                    group.addTask(priority: .utility) {
                        let settled = await self.settle(person)
                        return Lookup(person: person, settled: settled)
                    }
                    if limit == 1 { break }
                }
                if active == 0 { continue }
                guard let lookup = await group.next(), !Task.isCancelled else { break }
                let person = lookup.person
                active -= 1
                shown.removeAll { $0 == person }
                if lookup.settled {
                    failuresInARow = 0
                    pausesInARow = 0
                } else {
                    failuresInARow += 1
                    tries[person, default: 0] += 1
                    let retries = tries[person, default: 0] < Self.triesPerPass
                    if retries { queue.retry(person) } else { postpone(person) }
                    if active == 0 && (!queue.waiting.isEmpty || !arriving.isEmpty) {
                        // Lookups that fail together are one sign of trouble, so the wait doubles once for each pause.
                        if failuresInARow > 1 { pausesInARow += 1 }
                        await backOff(pausesInARow: pausesInARow)
                    }
                    if Task.isCancelled { break }
                    if retries { continue }
                }
                done += 1
                remaining?[person.kind, default: 0] -= 1
                close(person)
                if queue.new.contains(person) { newCount -= 1 } else { dueCount -= 1 }
                state = .running(done: done, total: queue.total)
            }
            group.cancelAll()
        }
        state = .idle
        guard !Task.isCancelled else { return }
        // The counts stay: they follow the library of the last sync, which can have fewer people than this pass.
        show(plan(all))
    }

    /// The place of the first shown performer that waits in the queue and has no try in this pass. A failed
    /// performer keeps its place at the end of the queue.
    private func shownIndex(in queue: Queue, tries: [Person: Int]) -> Int? {
        for person in shown where tries[person] == nil && store.cache.checked[person.key] == nil {
            if let index = queue.waiting.firstIndex(of: person) { return index }
        }
        return nil
    }

    /// Returns false when the pass is stopped before the connection suits it.
    private func waitForConnection() async -> Bool {
        while !Task.isCancelled {
            if isConnectionGood() { return true }
            state = .paused(.connection)
            await sleep(Self.connectionCheck)
        }
        return false
    }

    /// The wait after so many failures in a row: 1, 2, 4 minutes and so on, at most one hour.
    nonisolated static func backOffSeconds(afterFailures failures: Int) -> Int {
        failures < 1 ? 0 : min(3600, 60 * (1 << min(failures - 1, 6)))
    }

    /// One failure waits only for Wikimedia's Retry-After. Failures in a row point to a service problem: from
    /// the second, the pass waits 1, 2, 4 minutes and so on, at most one hour, or longer when Retry-After asks.
    private func backOff(pausesInARow pauses: Int) async {
        let backoff = Self.backOffSeconds(afterFailures: pauses)
        let wait = max(backoff, Int((await store.throttleHold()).rounded(.up)))
        guard wait > 0 else { return }
        state = .paused(.slowDown(until: now().addingTimeInterval(Double(wait))))
        await sleep(.seconds(wait))
    }

    /// A person that failed every try of the pass gets the due time of a check, without being marked checked.
    /// A person without their picture waits a short time instead, so that a lasting Commons failure costs one
    /// pass a day at most and the picture still arrives soon after Commons works again.
    private func postpone(_ person: Person) {
        if missesPicture(person) {
            let failures = (store.cache.pictureFailures[person.key] ?? 0) + 1
            let hours = min(Self.pictureWaitMaxHours, Self.pictureWaitHours * pow(2, Double(min(failures - 1, 10))))
            store.postponePicture(person.key, until: now().addingTimeInterval(hours * 3600), failures: failures)
        } else {
            store.postpone(person.key, due: dueDate(of: person))
        }
    }

    private func dueDate(of person: Person) -> Date {
        let days = Double(interval(of: person)) + min(max(jitter(), -Self.jitterDays), Self.jitterDays)
        return now().addingTimeInterval(days * 86_400)
    }

    /// Looks one person up, or asks again for their facts. Returns false when a request failed.
    private func settle(_ person: Person) async -> Bool {
        // A page can load the same person. Its answer settles them too, and a page request is no failed try.
        while !Task.isCancelled, store.loading.contains(person.tag) {
            // Only a cancelled pass ends this sleep early, and the next check sees that.
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard !Task.isCancelled else { return false }
        let before = portrait(of: person)
        let isNew = store.cache.checked[person.key] == nil
        var ok: Bool
        let qid = store.qid(of: person)
        if let qid, let facts = store.cache.people[qid], facts.sitelinkCount == nil {
            // Cached matches need measures even without a completed background check.
            ok = await store.refresh(qid)
        } else if missesPicture(person), let qid {
            ok = await store.retryPicture(qid)
        } else if !isNew, let qid {
            ok = await store.refresh(qid)
        } else {
            ok = await store.lookUp(person, again: !isNew)
        }
        guard !Task.isCancelled else { return false }
        // Facts without their picture do not settle a person, so the next pass asks Commons again.
        if ok, missesPicture(person) { ok = false }
        if ok {
            let soon = now().addingTimeInterval(Self.pageViewsWaitDays * 86_400)
            store.markChecked(person.key, at: now(), due: missesPageViews(person) ? soon : dueDate(of: person))
        }
        // Each lookup fetches the picture, so a page never waits for it and a changed one replaces the old (ADR 0059).
        if ok, let found = portrait(of: person) {
            store.queuePicture(person.key, portrait: found, old: before)
            if let work = store.cache.picturePending[person.key] { queuePicture(of: person, work: work) }
        }
        return ok
    }

    private func portrait(of person: Person) -> PersonPortrait? {
        store.facts(of: person)?.portrait
    }

    private func missesPicture(_ person: Person) -> Bool {
        store.facts(of: person)?.pictureUnread == true
    }

    private func missesPageViews(_ person: Person) -> Bool {
        store.facts(of: person)?.pageViewsUnread == true
    }

    private func queuePicture(of person: Person, work: PersonFactsStore.PictureWork) {
        pictureQueue.append((person, work))
        loadingPictures[person.kind, default: 0] += 1
        guard pictureWork.count < 2 else { return }
        let worker = UUID()
        let id = pictureID
        pictureWork[worker] = Task(priority: .utility) {
            defer { pictureWork[worker] = nil }
            while pictureID == id, !Task.isCancelled,
                let next = pictureQueue.firstIndex(where: { !activePictures.contains($0.0) })
            {
                let (person, work) = pictureQueue.remove(at: next)
                activePictures.insert(person)
                await keepQueuedPicture(of: person, work: work, id: id)
                guard pictureID == id else { return }
                activePictures.remove(person)
                loadingPictures[person.kind, default: 0] -= 1
            }
        }
    }

    private func keepQueuedPicture(of person: Person, work: PersonFactsStore.PictureWork, id: UUID) async {
        await store.saved()
        guard !Task.isCancelled, pictureID == id, isConnectionGood() else { return }
        let result = await keepPicture(work.portrait, work.old)
        guard !Task.isCancelled, pictureID == id else { return }
        switch result {
        case .kept: store.finishPicture(person.key, work: work)
        case .missing: withoutPicture.insert(person)
        case .failed: return
        }
        close(person)
    }
}
