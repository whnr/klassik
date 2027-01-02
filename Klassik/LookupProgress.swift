import Foundation
import Observation

/// How far one background job is.
struct LookupCount: Equatable, Sendable {
    var done: Int
    var total: Int
}

/// One job of the first background pass. The order gives priority to the line.
struct LookupJob: Equatable, Identifiable, Sendable {
    enum Kind: CaseIterable, Sendable { case composers, performers, works, workDates, covers }

    /// What a job waits for.
    enum Wait: Equatable, Sendable {
        /// The people lookup uses no metered connection.
        case metered
        case wikidata
        case musicBrainz
        case workDates
        /// Low Data Mode lets only the cover of what plays load (ADR 0059).
        case lowData
        case server
        /// Every job waits then, and the offline line has the place of the lookup line.
        case offline(OfflineState.Cause)
    }

    enum State: Equatable, Sendable {
        /// The job has not started, or nothing says why it stands still.
        case idle
        case running
        case waiting(Wait)
    }

    var kind: Kind
    /// Nil until the job has counted its work.
    var count: LookupCount?
    var state: State
    /// True while work is open that the count does not show, such as dates that arrive after the works.
    var owesMore = false

    var id: Kind { kind }
    /// A counted job without any work is done.
    var isDone: Bool { count.map { $0.done >= $0.total && !owesMore } ?? false }
    var isWaiting: Bool { if case .waiting = state { true } else { false } }
    /// The share of the bar.
    var share: Double {
        if isDone { return 1 }
        guard let count, count.total > 0 else { return 0 }
        return Double(count.done) / Double(count.total)
    }
}

/// What all passes say at one moment. It reads them and starts nothing.
struct LookupReading: Equatable, Sendable {
    var jobs: [LookupJob]

    var isDone: Bool { jobs.allSatisfy(\.isDone) }

    /// The job that the line follows: the first that runs. When nothing runs, the first that waits. A job without a
    /// number to show gives no line.
    var current: LookupJob? {
        let open = jobs.filter { !$0.isDone && ($0.count?.total ?? 0) > 0 }
        return open.first { $0.state == .running }
            ?? open.first { if case .waiting(.offline) = $0.state { false } else { $0.isWaiting } }
    }

    /// Offline, each open job keeps its count and waits for the one cause.
    func paused(by offline: OfflineState) -> LookupReading {
        guard case .offline(let cause) = offline else { return self }
        return LookupReading(
            jobs: jobs.map { job in
                var job = job
                if !job.isDone { job.state = .waiting(.offline(cause)) }
                return job
            })
    }

    /// Each reason once, in the order of the jobs.
    var waits: [LookupJob.Wait] {
        jobs.filter { !$0.isDone }.reduce(into: []) { waits, job in
            if case .waiting(let wait) = job.state, !waits.contains(wait) { waits.append(wait) }
        }
    }
}

extension LookupJob.State {
    /// A shorter pause is part of the normal pace of Wikimedia, and the line does not change for it.
    static let shortPause: TimeInterval = 30

    static func people(_ state: PersonSweep.State, isRunning: Bool, suitsLongRuns: Bool, now: Date) -> Self {
        // People that a pass left open, such as those without their picture, also wait for the better connection.
        guard isRunning else { return suitsLongRuns ? .idle : .waiting(.metered) }
        return switch state {
        // The pass looks at the connection only from time to time, so the connection itself decides here.
        case .paused(.connection): suitsLongRuns ? .running : .waiting(.metered)
        case .paused(.slowDown(let until)):
            until.timeIntervalSince(now) > shortPause ? .waiting(.wikidata) : .running
        default: .running
        }
    }

    /// A failed request ends the pass, and the next one goes on from there.
    static func works(isRunning: Bool, hasFailed: Bool, waitsFor wait: LookupJob.Wait = .musicBrainz) -> Self {
        isRunning ? .running : hasFailed ? .waiting(wait) : .idle
    }

    /// In Low Data Mode each request of a page starts and ends the worker at once, so the mode decides first.
    static func covers(isRunning: Bool, isConstrained: Bool, isUnanswered: Bool) -> Self {
        if isConstrained { return .waiting(.lowData) }
        if isUnanswered { return .waiting(.server) }
        return isRunning ? .running : .idle
    }
}

// MARK: Texts

extension LookupJob {
    var title: String {
        switch kind {
        case .composers: L("Composers")
        case .performers: L("Performers")
        case .works: L("Works")
        case .workDates: L("Work dates")
        case .covers: L("Album covers")
        }
    }

    /// The value at the end of a detail row.
    var trail: String {
        if isDone { return L("Done") }
        guard let count, count.total > 0 else { return L("Waiting") }
        return isWaiting ? L("Waiting, \(count.done) of \(count.total)") : L("\(count.done) of \(count.total)")
    }
}

extension LookupJob.Wait {
    var line: String {
        switch self {
        case .metered: L("Waiting for Wi-Fi.")
        case .wikidata, .workDates: L("Waiting for Wikidata.")
        case .musicBrainz: L("Waiting for MusicBrainz.")
        case .lowData: L("Paused in Low Data Mode.")
        case .server: L("Waiting for your server.")
        case .offline(let cause): OfflineState.offline(cause).line ?? ""
        }
    }

    /// The sentence under the detail.
    var reason: String {
        switch self {
        case .metered: L("Composer and performer info waits for Wi-Fi or other unmetered data.")
        case .wikidata, .workDates: L("Wikidata asked for a pause. Klassik goes on by itself.")
        case .musicBrainz: L("MusicBrainz does not answer. Klassik tries again by itself.")
        case .lowData: L("Album covers wait until Low Data Mode is off.")
        case .server: L("The server sends no covers now. Klassik tries again by itself.")
        case .offline(let cause): OfflineState.offline(cause).line ?? ""
        }
    }
}

// MARK: The line of the first pass

/// The job that drives the lookup line of Library and Chronology, until the first pass over the library of an account
/// is done. A later pass, such as the one after a sync, runs without the line.
@MainActor @Observable
final class LookupProgress {
    /// A different visible state must last this long before the line changes, so that nothing blinks.
    nonisolated static let settleTime = Duration.seconds(10)
    /// Work must last this long before a line comes. The line moves the page, so a short pass would move it down and up
    /// again under the finger of the listener.
    nonisolated static let appearTime = Duration.seconds(10)

    @ObservationIgnored var settle = LookupProgress.settleTime
    @ObservationIgnored var appear = LookupProgress.appearTime
    /// The job of the line, or nil for no line. New counts of the same job show at once.
    private(set) var job: LookupJob?
    /// True from the first sign-in of an account until every job of its first pass is done.
    private(set) var isUnfinished = false

    @ObservationIgnored private(set) var account: String?
    private let defaults: UserDefaults
    private let sleep: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private var isInBackground = false
    @ObservationIgnored private var read: (@MainActor () -> LookupReading?)?
    /// Changes with the account, so that an older observation ends.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pending: (look: LookupJob.State?, task: Task<Void, Never>)?

    init(
        defaults: UserDefaults = .standard,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.defaults = defaults
        self.sleep = sleep
    }

    func enterBackground() {
        isInBackground = true
        pending?.task.cancel()
        pending = nil
    }

    func enterForeground() {
        guard isInBackground else { return }
        isInBackground = false
        take(read?()?.current)
    }

    /// Follows the passes of an account. `read` gives nil while there is no library. Signing out forgets that
    /// the first pass was done, because the covers leave the device with the account.
    func attach(_ account: String?, read: @escaping @MainActor () -> LookupReading?) {
        guard account != self.account || account == nil else { return }
        stop()
        self.account = account
        guard let account else {
            defaults.removeObject(forKey: Setting.firstPassDone.rawValue)
            return
        }
        isUnfinished = defaults.string(forKey: Setting.firstPassDone.rawValue) != account
        guard isUnfinished else { return }
        self.read = read
        follow(generation)
    }

    private func stop() {
        generation += 1
        read = nil
        pending?.task.cancel()
        pending = nil
        job = nil
        isUnfinished = false
    }

    private func follow(_ generation: Int) {
        guard generation == self.generation, let read else { return }
        let reading = withObservationTracking {
            read()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.follow(generation) }
        }
        if let reading, reading.isDone {
            stop()
            defaults.set(account, forKey: Setting.firstPassDone.rawValue)
        } else {
            take(reading?.current)
        }
    }

    /// The sync result already shows the background state, so it need not wait to appear again.
    func showCurrent() {
        guard isUnfinished else { return }
        pending?.task.cancel()
        pending = nil
        job = read?()?.current
    }

    private func take(_ next: LookupJob?) {
        guard !isInBackground else { return }
        let look = next?.state
        if look == job?.state {
            pending?.task.cancel()
            pending = nil
            if job != next { job = next }
            return
        }
        if let pending, pending.look == look { return }
        pending?.task.cancel()
        let wait = job == nil ? appear : settle
        let sleep = sleep
        let task = Task { [weak self] in
            do { try await sleep(wait) } catch { return }
            guard !Task.isCancelled, let self else { return }
            pending = nil
            // Observation can arrive after this task wakes. A new look needs its own full wait.
            let latest = read?()?.current
            if latest?.state == look {
                job = latest
            } else {
                take(latest)
            }
        }
        pending = (look, task)
    }
}
