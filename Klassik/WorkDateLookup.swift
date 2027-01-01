import Foundation
import Observation

/// One query at a time, even when the listener asks for a work during a library pass.
@MainActor @Observable
final class WorkDateLookup {
    private(set) var isRunning = false
    @ObservationIgnored private var active: Task<Void, Error>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var activeRevision = 0
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored private var refreshed: Set<String> = []

    func open(in cache: Enrichment.Cache) -> Set<String> {
        Set(cache.works.values.filter { cache.isUndated($0) }.map(\.id)).subtracting(inFlight)
    }

    /// An answer for a refreshed work must not settle that work, even if the other dates are still valid.
    func invalidate(id: String) {
        if inFlight.contains(id) { refreshed.insert(id) }
    }

    func invalidate() {
        revision += 1
        active?.cancel()
    }

    func ask(
        ids: [String]?, service: Wikidata, cache: @escaping @MainActor () -> Enrichment.Cache,
        apply: @escaping @MainActor ([String], [String: Int]) throws -> Void
    ) async throws {
        let revision = revision
        let snapshot = cache()
        let requested = ids.map { Set($0) } ?? Set(snapshot.works.values.filter { snapshot.isUndated($0) }.map(\.id))
        while true {
            try Task.checkCancellation()
            guard revision == self.revision else { throw CancellationError() }
            if let active {
                let activeRevision = activeRevision
                let result = await active.result
                try Task.checkCancellation()
                guard revision == self.revision else { throw CancellationError() }
                if activeRevision == revision { try result.get() }
                continue
            }
            var pending = open(in: cache())
            pending.formIntersection(requested)
            guard !pending.isEmpty else { return }
            let batch = Array(pending.sorted().prefix(Wikidata.batchSize))
            isRunning = true
            inFlight = Set(batch)
            activeRevision = revision
            let task = Task<Void, Error> {
                defer {
                    self.active = nil
                    self.inFlight = []
                    self.refreshed = []
                    self.isRunning = false
                }
                let years = try await service.published(musicBrainzIDs: batch)
                try Task.checkCancellation()
                let valid = batch.filter { !self.refreshed.contains($0) }
                let validIDs = Set(valid)
                try apply(valid, years.filter { validIDs.contains($0.key) })
            }
            active = task
            let result = await task.result
            try Task.checkCancellation()
            guard revision == self.revision else { throw CancellationError() }
            try result.get()
        }
    }
}
