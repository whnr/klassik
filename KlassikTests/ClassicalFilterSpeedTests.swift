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
        nonisolated static let interval: UInt64 = 1_000_000
        private(set) var longest: UInt64 = 0
        private(set) var longestCPU: UInt64 = 0
        private(set) var longestSenderDelay: UInt64 = 0
        private(set) var longestQueueDelay: UInt64 = 0
        private var measured: UInt64 = 0
        private var unmeasured: UInt64 = 0
        private var last: UInt64 = 0
        private var lastCPU: UInt64 = 0
        private var end: UInt64?
        private let stop = DispatchSemaphore(value: 0)
        private let finished = DispatchGroup()

        var enoughCoverage: Bool {
            // A passing measurement must cover at least 80% of the work.
            measured > 0 && unmeasured <= measured / 4
        }

        private func cpuTime() -> UInt64 {
            var time = timespec()
            precondition(clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) == 0)
            return UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_nsec)
        }

        nonisolated static func beat(
            previous: UInt64, due: UInt64, sent: UInt64, callback: UInt64, end: UInt64
        ) -> (sender: UInt64, queue: UInt64, measured: UInt64, unmeasured: UInt64) {
            let sender = sent - due
            let queue = callback - sent
            let gap = min(callback, end) - previous
            // A punctual send must occur within one beat of the preceding callback.
            let covered = sent <= end && sender <= interval && due <= previous + interval
            return (sender, queue, covered ? gap : 0, covered ? 0 : gap)
        }

        private func recordCPU() {
            let cpu = cpuTime()
            longestCPU = max(longestCPU, cpu - lastCPU)
            lastCPU = cpu
        }

        private func record(due: UInt64, sent: UInt64) {
            let now = DispatchTime.now().uptimeNanoseconds
            let boundary = end ?? now
            guard last < boundary else { return }
            let sample = Self.beat(previous: last, due: due, sent: sent, callback: now, end: boundary)
            longestSenderDelay = max(longestSenderDelay, sample.sender)
            longestQueueDelay = max(longestQueueDelay, sample.queue)
            longest = max(longest, sample.measured)
            measured += sample.measured
            unmeasured += sample.unmeasured
            last = min(now, boundary)
            if end == nil { recordCPU() }
        }

        private func start(firstEnqueue: DispatchSemaphore?) {
            let stop = stop
            let finished = finished
            let interval = Self.interval
            lastCPU = cpuTime()
            last = DispatchTime.now().uptimeNanoseconds
            let firstDue = last + interval
            finished.enter()
            let thread = Thread {
                var due = firstDue
                var ready = firstEnqueue
                while stop.wait(timeout: DispatchTime(uptimeNanoseconds: due)) == .timedOut {
                    let deadline = due
                    let sent = DispatchTime.now().uptimeNanoseconds
                    DispatchQueue.main.async { self.record(due: deadline, sent: sent) }
                    ready?.signal()
                    ready = nil
                    // Keep the pace without sending a burst of old events after a late wakeup.
                    let periods = (sent - due) / interval + 1
                    due += periods * interval
                }
                finished.leave()
            }
            thread.qualityOfService = .userInteractive
            thread.start()
        }

        private func finish() async {
            let boundary = DispatchTime.now().uptimeNanoseconds
            end = boundary
            recordCPU()
            stop.signal()
            // Every sample already sent by the thread runs before this notification on the main queue.
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                finished.notify(queue: .main) { done.resume() }
            }
            unmeasured += boundary - last
        }

        static func measure(
            firstEnqueue: DispatchSemaphore? = nil, _ work: @MainActor () async throws -> Void
        ) async rethrows -> MainQueueWatch {
            let watch = MainQueueWatch()
            watch.start(firstEnqueue: firstEnqueue)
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
                + " measured=\(Double(measured) / 1_000_000)ms"
                + " not-measured=\(Double(unmeasured) / 1_000_000)ms"
        }
    }

    @Test func heartbeatTimestampArithmetic() {
        let late = MainQueueWatch.beat(
            previous: 0, due: 1_000_000, sent: 151_000_000, callback: 152_000_000, end: 152_000_000)
        #expect(late.sender == 150_000_000)
        #expect(late.queue == 1_000_000)
        #expect(late.measured == 0)
        #expect(late.unmeasured == 152_000_000)

        let edge = MainQueueWatch.beat(
            previous: 1_000_000, due: 2_000_000, sent: 2_500_000, callback: 104_000_000, end: 104_000_000)
        #expect(edge.measured == 103_000_000)
        #expect(edge.unmeasured == 0)

        let first = MainQueueWatch.beat(
            previous: 0, due: 1_000_000, sent: 1_500_000, callback: 105_000_000, end: 103_000_000)
        #expect(first.measured == 103_000_000)
        #expect(first.unmeasured == 0)

        let afterEnd = MainQueueWatch.beat(
            previous: 0, due: 1_000_000, sent: 151_000_000, callback: 152_000_000, end: 2_000_000)
        #expect(afterEnd.measured == 0)
        #expect(afterEnd.unmeasured == 2_000_000)
    }

    private nonisolated static func holdThread(after enqueued: DispatchSemaphore) {
        let result = enqueued.wait(timeout: .now() + .seconds(5))
        #expect(result == .success)
        Thread.sleep(forTimeInterval: 0.2)
    }

    @Test func theHeartbeatFindsABlockedMainThread() async {
        let enqueued = DispatchSemaphore(value: 0)
        let watch = await MainQueueWatch.measure(firstEnqueue: enqueued) {
            Self.holdThread(after: enqueued)
        }
        print("FILTER-HEARTBEAT main-thread-block=200ms\(watch.report)")
        #expect(watch.longestQueueDelay >= 180_000_000, "\(watch.report)")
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
            #expect(watch.enoughCoverage, "Inconclusive heartbeat coverage: \(report)")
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
            #expect(watch.enoughCoverage, "Inconclusive heartbeat coverage: \(report)")
            #expect(watch.longest < 50_000_000, "\(report)")
        }
    }
}
