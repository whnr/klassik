import Foundation
import Observation

/// How far one background job is.
struct LookupCount: Equatable, Sendable {
    var done: Int
    var total: Int
}

/// One job of the first background pass, in the order of the detail.
struct LookupJob: Equatable, Identifiable, Sendable {
    enum Kind: CaseIterable, Sendable { case composers, performers, works, workDates, covers }

    /// What a job waits for.
    enum Wait: Equatable, Sendable {
        /// The people lookup uses no metered connection (ADR 0042).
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

    /// The job that the line names: the first that runs. When nothing runs, the first that waits. A job without a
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
        case .works: L("Works in MusicBrainz")
        case .workDates: L("Works in Wikidata")
        case .covers: L("Covers")
        }
    }

    /// The sentence of the line. The catalog holds each whole text, so a language can order it.
    var line: String {
        let done = count?.done ?? 0
        let total = count?.total ?? 0
        guard case .waiting(let wait) = state else {
            return switch kind {
            case .composers: L("Still looking up composers: \(done) of \(total).")
            case .performers: L("Still looking up performers: \(done) of \(total).")
            case .works: L("Still looking up works in MusicBrainz: \(done) of \(total).")
            case .workDates: L("Still looking up works in Wikidata: \(done) of \(total).")
            case .covers: L("Still loading covers: \(done) of \(total).")
            }
        }
        switch wait {
        case .metered:
            return kind == .performers
                ? L("Performers wait for a connection that is not metered: \(done) of \(total).")
                : L("Composers wait for a connection that is not metered: \(done) of \(total).")
        case .wikidata:
            return kind == .performers
                ? L("Performers wait because Wikidata asked for a pause: \(done) of \(total).")
                : L("Composers wait because Wikidata asked for a pause: \(done) of \(total).")
        case .musicBrainz: return L("Works wait for MusicBrainz: \(done) of \(total).")
        case .workDates: return L("Works wait for Wikidata: \(done) of \(total).")
        case .lowData: return L("Covers wait while Low Data Mode is on: \(done) of \(total).")
        case .server: return L("Covers wait for the server: \(done) of \(total).")
        case .offline: return wait.reason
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
    /// The sentence under the detail.
    var reason: String {
        switch self {
        case .metered: L("Composers and performers wait for a connection that is not metered.")
        case .wikidata: L("Composers and performers wait because Wikidata asked for a pause.")
        case .musicBrainz: L("Works wait for MusicBrainz.")
        case .workDates: L("Works wait for Wikidata.")
        case .lowData: L("Covers wait while Low Data Mode is on.")
        case .server: L("Covers wait for the server.")
        case .offline(let cause): OfflineState.offline(cause).line ?? ""
        }
    }
}

// MARK: The line of the first pass

/// The job that the lookup line of Library and Chronology names, until the first pass over the library of an account
/// is done. A later pass, such as the one after a sync, runs without the line.
@MainActor @Observable
final class LookupProgress {
    /// Another job, a pause or the end of the work must last this long before the line changes, so that nothing blinks.
    nonisolated static let settleTime = Duration.seconds(1)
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
    @ObservationIgnored private var read: (@MainActor () -> LookupReading?)?
    /// Changes with the account, so that an older observation ends.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pending: (look: Look?, task: Task<Void, Never>)?

    /// What must stay the same for a new count to show at once.
    private struct Look: Equatable {
        var kind: LookupJob.Kind
        var state: LookupJob.State

        init?(_ job: LookupJob?) {
            guard let job else { return nil }
            kind = job.kind
            state = job.state
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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

    private func take(_ next: LookupJob?) {
        let look = Look(next)
        if look == Look(job) {
            pending?.task.cancel()
            pending = nil
            if job != next { job = next }
            return
        }
        // Before the first line, a change of the job is still the same wait: the line shows the job of its end.
        if let pending, pending.look == look || job == nil { return }
        pending?.task.cancel()
        let wait = job == nil ? appear : settle
        let task = Task { [weak self] in
            do { try await Task.sleep(for: wait) } catch { return }
            guard !Task.isCancelled, let self else { return }
            pending = nil
            // The counts can have moved on during the wait.
            job = read?()?.current
        }
        pending = (look, task)
    }
}
