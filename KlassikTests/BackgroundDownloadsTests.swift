import Foundation
import Testing

@testable import Klassik

struct BackgroundDownloadsTests {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    func makeDownloads() -> BackgroundDownloads {
        BackgroundDownloads(
            identifier: "test.\(UUID().uuidString)", staging: root.appending(path: "Application Support/incoming"))
    }

    /// A task that never runs: the tests drive the delegate by hand.
    func makeTask(_ songID: String) -> URLSessionDownloadTask {
        let task = URLSession(configuration: .ephemeral).downloadTask(with: URL(string: "https://music.example.org/a")!)
        task.taskDescription = songID
        return task
    }

    func makeFile(_ text: String) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: UUID().uuidString)
        try Data(text.utf8).write(to: file)
        return file
    }

    func answer(_ status: Int, type: String = "audio/flac") throws -> HTTPURLResponse {
        try #require(
            HTTPURLResponse(
                url: URL(string: "https://music.example.org/a")!, statusCode: status, httpVersion: nil,
                headerFields: ["Content-Type": type]))
    }

    func waitFor(_ downloads: BackgroundDownloads, _ task: URLSessionTask, count: Int) async {
        while downloads.waiterCount(task) < count { await Task.yield() }
    }

    @Test func recoveryRefusesACompletedBackgroundTransfer() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appending(path: "incoming")
        let downloads = BackgroundDownloads(
            identifier: "test.\(UUID().uuidString)", staging: staging, acceptsFiles: false)
        let server = InMemoryServer()
        let task = makeTask(BackgroundDownloads.key("a", of: server))
        downloads.received(try makeFile("bytes"), for: task, response: try answer(200))
        downloads.finish(task, error: nil)
        #expect(!FileManager.default.fileExists(atPath: staging.path()))
        await #expect(throws: CancellationError.self) { try await downloads.load("a", from: server) }
    }

    @Test func everyWaiterOfASharedTrackFinishes() async throws {
        let downloads = makeDownloads()
        let task = makeTask("a")
        let first = Task { try await downloads.join(task, resume: false) }
        let second = Task { try await downloads.join(task, resume: false) }
        await waitFor(downloads, task, count: 2)
        downloads.received(try makeFile("bytes"), for: task, response: try answer(200))
        downloads.finish(task, error: nil)
        let one = try await first.value
        let two = try await second.value
        #expect(one != two)
        #expect(try String(contentsOf: one, encoding: .utf8) == "bytes")
        #expect(try String(contentsOf: two, encoding: .utf8) == "bytes")
    }

    @Test func copiesExistBeforeTheFirstWaiterMovesTheFile() async throws {
        let downloads = makeDownloads()
        // A slow copy gives the first consumer time to move the staged file, as TrackStore does.
        downloads.copyFile = {
            Thread.sleep(forTimeInterval: 0.3)
            try FileManager.default.copyItem(at: $0, to: $1)
        }
        let task = makeTask("a")
        let first = Task {
            let file = try await downloads.join(task, resume: false)
            let moved = file.appendingPathExtension("moved")
            try FileManager.default.moveItem(at: file, to: moved)
            return moved
        }
        let second = Task { try await downloads.join(task, resume: false) }
        await waitFor(downloads, task, count: 2)
        downloads.received(try makeFile("bytes"), for: task, response: try answer(200))
        downloads.finish(task, error: nil)
        _ = try await first.value
        let copy = try await second.value
        #expect(try String(contentsOf: copy, encoding: .utf8) == "bytes")
    }

    @Test func attachCallsTheEarlierHandlerToo() async {
        let downloads = makeDownloads()
        let calls = LockedCalls()
        downloads.attach { calls.add(1) }
        downloads.attach { calls.add(2) }
        downloads.urlSessionDidFinishEvents(forBackgroundURLSession: URLSession(configuration: .ephemeral))
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { done.resume() }
        }
        #expect(calls.values == [1, 2])
    }

    @Test func refusedAnswerFailsEveryWaiter() async throws {
        let downloads = makeDownloads()
        let task = makeTask("a")
        let first = Task { try await downloads.join(task, resume: false) }
        let second = Task { try await downloads.join(task, resume: false) }
        await waitFor(downloads, task, count: 2)
        downloads.received(try makeFile("not found"), for: task, response: try answer(404))
        downloads.finish(task, error: nil)
        for waiter in [first, second] {
            await #expect(throws: SubsonicError.self) { try await waiter.value }
        }
    }

    /// A Wi-Fi login page answers with status 200. It is no answer of the server, and the next load finds no file.
    @Test func aLoginPageFailsEveryWaiterAndLeavesNoFile() async throws {
        let downloads = makeDownloads()
        let task = makeTask("a")
        let first = Task { try await downloads.join(task, resume: false) }
        let second = Task { try await downloads.join(task, resume: false) }
        await waitFor(downloads, task, count: 2)
        let page = try answer(200, type: "text/html; charset=utf-8")
        downloads.received(try makeFile("<html>Sign in to Wi-Fi</html>"), for: task, response: page)
        downloads.finish(task, error: nil)
        for waiter in [first, second] {
            await #expect(throws: SubsonicError.notSubsonic) { try await waiter.value }
        }
        let staged = root.appending(path: "Application Support/incoming/a")
        #expect(!FileManager.default.fileExists(atPath: staged.path(percentEncoded: false)))
    }

    @Test func transportErrorFailsTheWaiter() async throws {
        let downloads = makeDownloads()
        let task = makeTask("a")
        let waiter = Task { try await downloads.join(task, resume: false) }
        await waitFor(downloads, task, count: 1)
        downloads.finish(task, error: URLError(.notConnectedToInternet))
        await #expect(throws: URLError.self) { try await waiter.value }
    }

    @Test func cancellingOneWaiterKeepsTheOther() async throws {
        let downloads = makeDownloads()
        let task = makeTask("a")
        let first = Task { try await downloads.join(task, resume: false) }
        let second = Task { try await downloads.join(task, resume: false) }
        await waitFor(downloads, task, count: 2)
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(task.state != .canceling)
        downloads.received(try makeFile("bytes"), for: task, response: try answer(200))
        downloads.finish(task, error: nil)
        #expect(try String(contentsOf: try await second.value, encoding: .utf8) == "bytes")
    }

    @Test func cancellingTheLastWaiterStopsTheTask() async throws {
        let downloads = makeDownloads()
        let task = makeTask("a")
        let waiter = Task { try await downloads.join(task, resume: false) }
        await waitFor(downloads, task, count: 1)
        waiter.cancel()
        await #expect(throws: CancellationError.self) { try await waiter.value }
        #expect(downloads.waiterCount(task) == 0)
        #expect(task.state == .canceling || task.state == .completed)
    }

    @Test func fileOfATransferWithoutWaiterStaysForTheNextLoad() async throws {
        let downloads = makeDownloads()
        let server = InMemoryServer()
        let task = makeTask(BackgroundDownloads.key("a", of: server))
        downloads.received(try makeFile("bytes"), for: task, response: try answer(200))
        downloads.finish(task, error: nil)
        let file = try await downloads.load("a", from: server)
        #expect(try String(contentsOf: file, encoding: .utf8) == "bytes")
    }

    /// Two servers can use one song ID, and the system can deliver a file after the sign-out of its account.
    @Test func aStagedFileOfAnotherAccountIsNeverTaken() async throws {
        let downloads = makeDownloads()
        let own = InMemoryServer()
        let sample = InMemoryServer()
        for (server, text) in [(own, "own"), (sample, "sample")] {
            let task = makeTask(BackgroundDownloads.key("a", of: server))
            downloads.received(try makeFile(text), for: task, response: try answer(200))
            downloads.finish(task, error: nil)
        }
        let file = try await downloads.load("a", from: own)
        #expect(try String(contentsOf: file, encoding: .utf8) == "own")
        // Nothing takes the other file any more, so it leaves the device.
        let left = root.appending(path: "Application Support/incoming/\(BackgroundDownloads.key("a", of: sample))")
        #expect(!FileManager.default.fileExists(atPath: left.path(percentEncoded: false)))
    }

    @Test func aRunningTransferOfAnotherAccountIsNeverJoined() {
        let own = BackgroundDownloads.key("a", of: InMemoryServer())
        let sample = BackgroundDownloads.key("a", of: InMemoryServer())
        let other = makeTask(sample)
        #expect(BackgroundDownloads.running(own, among: [other]) == nil)
        let task = makeTask(own)
        #expect(BackgroundDownloads.running(own, among: [other, task]) === task)
    }

    @Test func byteCountsBelongToOneAccount() {
        let downloads = makeDownloads()
        let own = InMemoryServer()
        let sample = InMemoryServer()
        downloads.urlSession(
            .shared, downloadTask: makeTask(BackgroundDownloads.key("a", of: sample)), didWriteData: 50,
            totalBytesWritten: 50, totalBytesExpectedToWrite: 100)
        #expect(downloads.bytes(of: "a", from: sample)?.received == 50)
        #expect(downloads.bytes(of: "a", from: own) == nil)
    }

    @Test func byteCountsFollowDelegateDeliveryAndClearOnFailure() {
        let downloads = makeDownloads()
        let task = makeTask("a")
        downloads.urlSession(
            .shared, downloadTask: task, didWriteData: 50, totalBytesWritten: 50, totalBytesExpectedToWrite: 100)
        #expect(downloads.progress.snapshot("a")?.received == 50)
        #expect(downloads.progress.snapshot("a")?.expected == 100)
        downloads.finish(task, error: URLError(.networkConnectionLost))
        #expect(downloads.progress.snapshot("a") == nil)
    }

    @Test func foregroundCountsUseTheSongIDAndKeepUnknownLengthsUnknown() {
        let counts = DownloadProgress(songID: "a")
        let task = makeTask("other")
        counts.urlSession(
            .shared, downloadTask: task, didWriteData: 50, totalBytesWritten: 50, totalBytesExpectedToWrite: -1)
        #expect(counts.snapshot("a")?.received == 50)
        #expect(counts.snapshot("a")?.expected == nil)
        #expect(counts.snapshot("other") == nil)
    }

    @Test func completionHandlerRunsOnceWhenTheSessionHasDeliveredItsEvents() async throws {
        let downloads = makeDownloads()
        await confirmation { called in
            await withCheckedContinuation { done in
                downloads.attach {
                    called()
                    done.resume()
                }
                downloads.urlSessionDidFinishEvents(forBackgroundURLSession: URLSession.shared)
                downloads.urlSessionDidFinishEvents(forBackgroundURLSession: URLSession.shared)
            }
        }
    }
}

final class LockedCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Int] = []
    func add(_ value: Int) {
        lock.lock()
        stored.append(value)
        lock.unlock()
    }

    var values: [Int] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
