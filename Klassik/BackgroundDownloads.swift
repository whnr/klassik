import Foundation

/// Loads the tracks of explicit downloads through a session that the system owns. The system keeps its transfers
/// running while Klassik is suspended, and starts Klassik again to hand over the result. A foreground session
/// stops with the app.
final class BackgroundDownloads: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    // Recovery reports marker read errors. Until then, a late transfer must not write a file.
    static let shared = BackgroundDownloads(
        acceptsFiles: (try? DeviceDataReset().isPending()) == false)

    let progress = DownloadProgress()
    // The delegate and cancellation handlers share the tasks and the staging directory.
    private let lock = NSLock()
    /// Every download that waits for a task. Recordings that share a track join the same task.
    private var waiters: [Int: [(id: UUID, continuation: CheckedContinuation<URL, any Error>)]] = [:]
    /// The system's call that ends a relaunch for background events, held until the session has delivered them.
    private var completion: (() -> Void)?
    /// Why the answer of a task holds no audio, by task identifier.
    private var refused: [Int: SubsonicError] = [:]
    private let staging: URL
    /// Copies the staged file for a later waiter; a test replaces it.
    var copyFile: @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
    private var session: URLSession!
    private let identifier: String
    private var acceptsFiles: Bool
    private var invalidated = false
    private var invalidation: CheckedContinuation<Void, Never>?

    init(
        identifier: String = "de.whnr.klassik.downloads",
        staging: URL = .applicationSupportDirectory.appending(path: "downloads-incoming"),
        acceptsFiles: Bool = true
    ) {
        self.staging = staging
        self.identifier = identifier
        self.acceptsFiles = acceptsFiles
        super.init()
        openSession()
    }

    private func openSession() {
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.allowsConstrainedNetworkAccess = true
        configuration.waitsForConnectivity = true
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// The name of a transfer and its staged file: the folder of the account, then the song ID. Two servers can use the
    /// same song ID, and a transfer can outlive the sign-out of its account.
    static func key(_ songID: String, of server: any ServerPort) -> String { "\(folder(of: server))/\(songID)" }

    /// The listening data key names the server and the user.
    private static func folder(of server: any ServerPort) -> String { ImageStore.name(server.listeningDataKey) }

    /// The transfer of `key` that still runs.
    static func running(_ key: String, among tasks: [URLSessionTask]) -> URLSessionTask? {
        tasks.first { $0.taskDescription == key && ($0.state == .running || $0.state == .suspended) }
    }

    func bytes(of songID: String, from server: any ServerPort) -> DownloadProgress.Bytes? {
        progress.snapshot(Self.key(songID, of: server))
    }

    /// The file of one track. A transfer that ended while no one waited left its file in the staging folder, so a
    /// download that starts again after a relaunch takes that file, or joins the transfer that still runs.
    func load(_ songID: String, from server: any ServerPort) async throws -> URL {
        let key = Self.key(songID, of: server)
        let (current, staged) = lock.withLock { () -> (URLSession?, URL?) in
            guard acceptsFiles else { return (nil, nil) }
            removeStagedFiles(outside: Self.folder(of: server))
            return (session, stagedFile(key))
        }
        guard let current else { throw CancellationError() }
        if let staged { return staged }
        let running = Self.running(key, among: await current.allTasks)
        guard lock.withLock({ acceptsFiles && session === current }), !Task.isCancelled else {
            throw CancellationError()
        }
        let task = running ?? current.downloadTask(with: server.streamURL(songID: songID))
        task.taskDescription = key
        return try await join(task, resume: running == nil)
    }

    /// Only one account is signed in, so nothing takes the files of another one any more.
    private func removeStagedFiles(outside account: String) {
        // Without the folder nothing is staged.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: staging.path(percentEncoded: false))) ?? []
        for name in names where name != account {
            // A file that stays costs only space, and the next load tries again.
            try? FileManager.default.removeItem(at: staging.appending(path: name))
        }
    }

    /// Waits for the end of a task. A recording that shares the track joins the same task, so cancelling one wait
    /// stops the task only when no other wait remains.
    func join(_ task: URLSessionTask, resume: Bool) async throws -> URL {
        let id = UUID()
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    lock.lock()
                    guard acceptsFiles else {
                        lock.unlock()
                        continuation.resume(throwing: CancellationError())
                        task.cancel()
                        return
                    }
                    waiters[task.taskIdentifier, default: []].append((id, continuation))
                    lock.unlock()
                    if resume { task.resume() }
                    // The cancel can run before the registration above.
                    if Task.isCancelled { leave(task, id) }
                    // The task can end between the lookup and the registration above.
                    if task.state == .completed { finish(task, error: task.error) }
                }
            } onCancel: {
                leave(task, id)
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    private func leave(_ task: URLSessionTask, _ id: UUID) {
        lock.lock()
        let own = waiters[task.taskIdentifier]?.first { $0.id == id }
        waiters[task.taskIdentifier]?.removeAll { $0.id == id }
        let others = !(waiters[task.taskIdentifier] ?? []).isEmpty
        lock.unlock()
        own?.continuation.resume(throwing: CancellationError())
        if !others { task.cancel() }
    }

    /// The number of downloads that wait for a task.
    func waiterCount(_ task: URLSessionTask) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return waiters[task.taskIdentifier]?.count ?? 0
    }

    /// Keeps the system's handler for a relaunch. The session is created by now, so its events arrive and
    /// `urlSessionDidFinishEvents` calls the handler.
    func attach(completion: @escaping () -> Void) {
        lock.lock()
        guard !invalidated else {
            lock.unlock()
            nonisolated(unsafe) let call = completion
            DispatchQueue.main.async { call() }
            return
        }
        let earlier = self.completion
        self.completion = {
            earlier?()
            completion()
        }
        lock.unlock()
    }

    private func stagedFile(_ key: String) -> URL? {
        let file = staging.appending(path: key)
        return FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) ? file : nil
    }

    func finish(_ task: URLSessionTask, error: (any Error)?) {
        lock.lock()
        let joined = waiters.removeValue(forKey: task.taskIdentifier) ?? []
        let refusal = refused.removeValue(forKey: task.taskIdentifier)
        let accepted = acceptsFiles
        if let key = task.taskDescription { progress.remove(key) }
        guard !joined.isEmpty else {
            lock.unlock()
            return
        }
        let staged = task.taskDescription.flatMap(stagedFile)
        // Each download moves its file away, so every waiter after the first gets its own copy. All copies exist
        // before any waiter resumes: the first consumer can move the staged file at once.
        var results: [Result<URL, any Error>] = []
        for index in joined.indices {
            if !accepted {
                results.append(.failure(CancellationError()))
            } else if let refusal {
                results.append(.failure(refusal))
            } else if let error {
                results.append(.failure(error))
            } else if let staged {
                if index == 0 {
                    results.append(.success(staged))
                } else {
                    let target = staged.appendingPathExtension(UUID().uuidString)
                    results.append(
                        Result {
                            try copyFile(staged, target)
                            return target
                        })
                }
            } else {
                results.append(.failure(URLError(.cannotParseResponse)))
            }
        }
        lock.unlock()
        for (entry, result) in zip(joined, results) {
            entry.continuation.resume(with: result)
        }
    }

    /// The invalidation callback follows every task callback, even for a transfer from an earlier launch.
    func discard() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            acceptsFiles = false
            if invalidated {
                lock.unlock()
                continuation.resume()
                return
            }
            invalidation = continuation
            let current = session
            lock.unlock()
            current?.invalidateAndCancel()
        }
    }

    func reopen() {
        lock.withLock {
            acceptsFiles = true
            guard invalidated else { return }
            openSession()
            invalidated = false
        }
    }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
        lock.lock()
        invalidated = true
        let waiting = invalidation
        invalidation = nil
        progress.clear()
        lock.unlock()
        urlSessionDidFinishEvents(forBackgroundURLSession: session)
        waiting?.resume()
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let key = downloadTask.taskDescription else { return }
        progress.update(key, received: totalBytesWritten, expected: totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        received(location, for: downloadTask, response: downloadTask.response)
    }

    /// Takes the file of a finished transfer. The system deletes `location` when the delegate call returns, so the
    /// file moves now, also when no download waits.
    func received(_ location: URL, for task: URLSessionTask, response: URLResponse?) {
        lock.lock()
        defer { lock.unlock() }
        guard acceptsFiles else { return }
        if let refusal = SubsonicError.refusal(of: response) {
            refused[task.taskIdentifier] = refusal
            return
        }
        guard let key = task.taskDescription else { return }
        let target = staging.appending(path: key)
        // The move below fails without the folder, and it records why.
        try? FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.moveItem(at: location, to: target)
        } catch {
            DownloadFailure.record(error, song: target.lastPathComponent)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        finish(task, error: error)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        let handler = completion
        completion = nil
        lock.unlock()
        if let handler {
            nonisolated(unsafe) let call = handler
            DispatchQueue.main.async { call() }
        }
    }
}
