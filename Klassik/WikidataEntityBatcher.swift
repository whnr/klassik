import Foundation

/// Combines the entity IDs of concurrent composer lookups when they ask for the same fields and languages.
/// Wikidata allows 50 IDs per unauthenticated Action API request.
actor WikidataEntityBatcher {
    struct Fields: Hashable, Sendable {
        var properties: String
        var languages: String
    }

    private struct Request: Sendable {
        var ids: [String]
        var continuation: CheckedContinuation<Data, any Error>
    }

    private struct Batch: Sendable {
        var id = UUID()
        var requests: [UUID: Request] = [:]
        var ids: Set<String> { Set(requests.values.flatMap(\.ids)) }
    }

    private struct Flight {
        var requests: [UUID: Request]
        var task: Task<Void, Never>
    }

    private var waiting: [Fields: Batch] = [:]
    private var sending: [UUID: Flight] = [:]
    private static let limit = 50
    /// Gives the next paced name search time to answer.
    private static let collectionTime = Duration.milliseconds(400)

    func data(
        ids: [String], fields: Fields, fetch: @escaping @Sendable ([String]) async throws -> Data
    ) async throws -> Data {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if let batch = waiting[fields], batch.ids.union(ids).count > Self.limit {
                    waiting[fields] = nil
                    send(batch, fetch: fetch)
                }
                if waiting[fields] == nil {
                    let batch = Batch()
                    waiting[fields] = batch
                    Task {
                        do { try await Task.sleep(for: Self.collectionTime) } catch { return }
                        guard let pending = waiting[fields], pending.id == batch.id else { return }
                        waiting[fields] = nil
                        send(pending, fetch: fetch)
                    }
                }
                waiting[fields]?.requests[id] = Request(ids: ids, continuation: continuation)
            }
        } onCancel: {
            Task { await self.cancel(id, fields: fields) }
        }
    }

    private func cancel(_ id: UUID, fields: Fields) {
        if let request = waiting[fields]?.requests.removeValue(forKey: id) {
            request.continuation.resume(throwing: CancellationError())
            return
        }
        guard let batch = sending.first(where: { $0.value.requests[id] != nil })?.key,
            let request = sending[batch]?.requests.removeValue(forKey: id)
        else { return }
        request.continuation.resume(throwing: CancellationError())
        if sending[batch]?.requests.isEmpty == true {
            sending.removeValue(forKey: batch)?.task.cancel()
        }
    }

    private func send(_ batch: Batch, fetch: @escaping @Sendable ([String]) async throws -> Data) {
        guard !batch.requests.isEmpty else { return }
        let ids = batch.ids.sorted()
        let id = batch.id
        let task = Task {
            let result: Result<Data, any Error>
            do {
                result = .success(try await fetch(ids))
            } catch {
                result = .failure(error)
            }
            guard let flight = sending.removeValue(forKey: id) else { return }
            for request in flight.requests.values { request.continuation.resume(with: result) }
        }
        sending[id] = Flight(requests: batch.requests, task: task)
    }
}
