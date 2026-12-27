import Darwin
import Foundation
import Testing

@testable import Klassik

/// Times an edit of the classical filter on a library of realistic size: 32,000 tracks on 4,000 albums, half of them
/// classical. The run prints the numbers. Only the measure job sets limits, because other tests share the main actor.
@Suite(.serialized)
@MainActor
struct ClassicalFilterSpeedTests {
    /// Includes the wakeup of a Swift task as well as delivery to the main actor.
    @MainActor
    final class SwiftSleepWatch {
        var longest = Duration.zero

        func run() async {
            let clock = ContinuousClock()
            var last = clock.now
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(1)) } catch { return }
                let now = clock.now
                longest = max(longest, now - last)
                last = now
            }
        }
    }

    /// Measures the delivery of a main-queue event without using the Swift cooperative executor to send it.
    @MainActor
    final class MainQueueWatch {
        private(set) var longest: UInt64 = 0
        private(set) var longestCPU: UInt64 = 0
        private(set) var longestSenderDelay: UInt64 = 0
        private(set) var longestQueueDelay: UInt64 = 0
        private var lastCPU: UInt64 = 0
        private let stop = DispatchSemaphore(value: 0)
        private let finished = DispatchGroup()

        private func cpuTime() -> UInt64 {
            var time = timespec()
            precondition(clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) == 0)
            return UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_nsec)
        }

        private func record(due: DispatchTime, sent: DispatchTime) {
            let now = DispatchTime.now()
            longest = max(longest, now.uptimeNanoseconds - due.uptimeNanoseconds)
            longestSenderDelay = max(longestSenderDelay, sent.uptimeNanoseconds - due.uptimeNanoseconds)
            longestQueueDelay = max(longestQueueDelay, now.uptimeNanoseconds - sent.uptimeNanoseconds)
            let cpu = cpuTime()
            longestCPU = max(longestCPU, cpu - lastCPU)
            lastCPU = cpu
        }

        private func start() async {
            let stop = stop
            let finished = finished
            finished.enter()
            await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
                let thread = Thread {
                    let interval: UInt64 = 5_000_000
                    var due = DispatchTime(uptimeNanoseconds: DispatchTime.now().uptimeNanoseconds + interval)
                    DispatchQueue.main.async {
                        self.lastCPU = self.cpuTime()
                        ready.resume()
                    }
                    while stop.wait(timeout: due) == .timedOut {
                        let sent = DispatchTime.now()
                        let deadline = due
                        DispatchQueue.main.async { self.record(due: deadline, sent: sent) }
                        // Keep the pace without sending a burst of old events after a late wakeup.
                        let periods = (sent.uptimeNanoseconds - due.uptimeNanoseconds) / interval + 1
                        due = DispatchTime(uptimeNanoseconds: due.uptimeNanoseconds + periods * interval)
                    }
                    // A stop can reach the thread before it gets CPU time for an overdue sample.
                    let sent = DispatchTime.now()
                    if sent >= due {
                        let deadline = due
                        DispatchQueue.main.async { self.record(due: deadline, sent: sent) }
                    }
                    finished.leave()
                }
                thread.qualityOfService = .userInteractive
                thread.start()
            }
        }

        private func finish() async {
            stop.signal()
            // Every sample already sent by the thread runs before this notification on the main queue.
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                finished.notify(queue: .main) { done.resume() }
            }
        }

        static func measure(_ work: @MainActor () async throws -> Void) async rethrows -> MainQueueWatch {
            let watch = MainQueueWatch()
            await watch.start()
            do {
                try await work()
            } catch {
                await watch.finish()
                throw error
            }
            await watch.finish()
            return watch
        }

        var report: String {
            " longest-main-stall=\(Double(longest) / 1_000_000)ms"
                + " longest-main-cpu=\(Double(longestCPU) / 1_000_000)ms"
                + " longest-heartbeat-sender-delay=\(Double(longestSenderDelay) / 1_000_000)ms"
                + " longest-heartbeat-queue-delay=\(Double(longestQueueDelay) / 1_000_000)ms"
        }
    }

    private nonisolated static func holdThread() {
        Thread.sleep(forTimeInterval: 0.2)
    }

    @Test func theHeartbeatFindsABlockedMainThread() async {
        let watch = await MainQueueWatch.measure { Self.holdThread() }
        print("FILTER-HEARTBEAT main-thread-block=200ms\(watch.report)")
        #expect(watch.longest >= 180_000_000, "\(watch.report)")
    }

    @Test func theHeartbeatRunsWhileSwiftWorkersAreDelayed() async {
        let clock = ContinuousClock()
        let sleepWatch = SwiftSleepWatch()
        let watching = Task { await sleepWatch.run() }
        defer { watching.cancel() }
        let start = clock.now
        let watch = await MainQueueWatch.measure {
            // Occupy cooperative workers with bounded waits while the main queue remains free.
            let workers = (0..<ProcessInfo.processInfo.activeProcessorCount).map { _ in
                Task.detached(priority: .userInitiated) { Self.holdThread() }
            }
            for worker in workers { await worker.value }
        }
        let elapsed = clock.now - start
        #expect(elapsed >= .milliseconds(200))
        let report =
            "FILTER-HEARTBEAT worker-wait=\(SearchSpeedTests.milliseconds(elapsed))ms"
            + watch.report
            + " longest-swift-sleep-gap=\(SearchSpeedTests.milliseconds(sleepWatch.longest))ms"
        print(report)
        if LatencyLimits.enforced {
            #expect(watch.longest < 100_000_000, "\(report)")
        }
    }

    @Test func anEditDoesNotHoldTheMainActor() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let store = CredentialStore(defaults: defaults)
        defer {
            store.clear()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let listener = ClassicalFilterTests.joe
        let songs = SearchSpeedTests.songs().enumerated().map { position, song in
            var song = song
            song.genres = [.init(name: (position / 8).isMultiple(of: 2) ? "Classical" : "Pop")]
            return song
        }
        let cache = root.appending(path: "library.json")
        try LibraryCache(server: listener.url, username: listener.username, syncedAt: .now, songs: songs)
            .write(to: cache)
        try store.save(listener)
        // The whole app model, so that the work of the other modules on a new index counts too.
        let model = AppModel(
            store: store, library: Library(cacheURL: cache, defaults: defaults),
            listener: ListenerData(folder: root.appending(path: "listeners")), defaults: defaults,
            trackStore: TrackStore(
                cacheFolder: root.appending(path: "tracks"), downloadFolder: root.appending(path: "downloads"),
                defaults: defaults))
        let library = model.library
        await library.load(for: listener)
        let version = library.indexVersion
        #expect(library.totals.albums == 2000)

        let clock = ContinuousClock()
        let sleepWatch = SwiftSleepWatch()
        let watching = Task { await sleepWatch.run() }
        defer { watching.cancel() }
        try await Task.sleep(for: .milliseconds(50))
        var edit = Duration.zero
        var build = Duration.zero
        let watch = await MainQueueWatch.measure {
            sleepWatch.longest = .zero
            let start = clock.now
            edit = clock.measure { library.filter = ClassicalFilter([[.hasWork]]) }
            // The edit returns before the index changes, on any machine.
            #expect(library.indexVersion == version)
            await library.filterBuild?.value
            build = clock.now - start
        }
        try await Task.sleep(for: .milliseconds(5))
        watching.cancel()
        #expect(library.indexVersion == version + 1)
        #expect(library.totals.albums == 4000)

        let report =
            "FILTER-SPEED songs=\(songs.count) edit=\(SearchSpeedTests.milliseconds(edit))ms"
            + watch.report
            + " longest-swift-sleep-gap=\(SearchSpeedTests.milliseconds(sleepWatch.longest))ms"
            + " index-ready=\(SearchSpeedTests.milliseconds(build))ms"
        print(report)
        if LatencyLimits.enforced {
            #expect(edit < .milliseconds(16), "\(report)")
            #expect(watch.longest < 100_000_000, "\(report)")
            #expect(watch.longestCPU < 100_000_000, "\(report)")
        }
    }
    /// The counts of the picker on the same library with 400 genres. Each answer reads every album for every genre.
    @Test func theCountsDoNotHoldTheMainActor() async throws {
        let device = try ClassicalFilterTests.Device()
        defer { device.clear() }
        let songs = SearchSpeedTests.songs().enumerated().map { position, song in
            var song = song
            let album = position / 8
            song.genres = [album.isMultiple(of: 2) ? "Classical" : "Pop", "Style \(album % 398)"]
                .map { Song.Genre(name: $0) }
            return song
        }
        let library = try await device.launch(songs)
        let clock = ContinuousClock()
        let launched = clock.now
        await library.filterBuild?.value
        let tags = clock.now - launched
        #expect(await library.filterChoices(in: .genres, narrowing: "", joining: nil)?.count == 200)

        let sleepWatch = SwiftSleepWatch()
        let watching = Task { await sleepWatch.run() }
        defer { watching.cancel() }
        try await Task.sleep(for: .milliseconds(50))

        // The questions of a listener who types a genre into an open condition.
        var slowest = Duration.zero
        let watch = try await MainQueueWatch.measure {
            sleepWatch.longest = .zero
            for text in ["", "s", "st", "sty", "styl", "style", "style 1", "style 12"] {
                for joining in [nil, 0] {
                    let start = clock.now
                    let choices = try #require(
                        await library.filterChoices(in: .genres, narrowing: text, joining: joining))
                    slowest = max(slowest, clock.now - start)
                    #expect(!choices.isEmpty)
                }
            }
        }
        try await Task.sleep(for: .milliseconds(5))
        watching.cancel()

        let report =
            "FILTER-SPEED counts songs=\(songs.count) genres=400"
            + " slowest-answer=\(SearchSpeedTests.milliseconds(slowest))ms"
            + watch.report
            + " longest-swift-sleep-gap=\(SearchSpeedTests.milliseconds(sleepWatch.longest))ms"
            + " tags-ready=\(SearchSpeedTests.milliseconds(tags))ms"
        print(report)
        if LatencyLimits.enforced {
            #expect(slowest < .milliseconds(100), "\(report)")
            #expect(watch.longest < 50_000_000, "\(report)")
        }
    }
}
