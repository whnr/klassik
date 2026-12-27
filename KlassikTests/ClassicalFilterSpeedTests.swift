import Darwin
import Foundation
import Testing

@testable import Klassik

/// Times an edit of the classical filter on a library of realistic size: 32,000 tracks on 4,000 albums, half of them
/// classical. The run prints the numbers. Only the measure job sets limits, because other tests share the main actor.
@MainActor
struct ClassicalFilterSpeedTests {
    /// Looks at the clock on the main actor once in a millisecond. CPU time distinguishes work from scheduling delay.
    @MainActor
    final class StallWatch {
        var longest = Duration.zero
        var longestCPU: UInt64 = 0

        private func cpuTime() -> UInt64 {
            var time = timespec()
            precondition(clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) == 0)
            return UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_nsec)
        }

        func run() async {
            let clock = ContinuousClock()
            var last = clock.now
            var lastCPU = cpuTime()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1))
                let now = clock.now
                longest = max(longest, now - last)
                let cpu = cpuTime()
                longestCPU = max(longestCPU, cpu - lastCPU)
                lastCPU = cpu
                last = now
            }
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
        let watch = StallWatch()
        let watching = Task { await watch.run() }
        // The first look of the watch must not fall into the build.
        try await Task.sleep(for: .milliseconds(50))
        watch.longest = .zero
        watch.longestCPU = 0

        let start = clock.now
        let edit = clock.measure { library.filter = ClassicalFilter([[.hasWork]]) }
        // The edit returns before the index changes, on any machine.
        #expect(library.indexVersion == version)
        await library.filterBuild?.value
        let build = clock.now - start
        try await Task.sleep(for: .milliseconds(5))
        watching.cancel()
        let longest = watch.longest
        #expect(library.indexVersion == version + 1)
        #expect(library.totals.albums == 4000)

        let report =
            "FILTER-SPEED songs=\(songs.count) edit=\(SearchSpeedTests.milliseconds(edit))ms"
            + " longest-main-stall=\(SearchSpeedTests.milliseconds(longest))ms"
            + " longest-main-cpu=\(Double(watch.longestCPU) / 1_000_000)ms"
            + " index-ready=\(SearchSpeedTests.milliseconds(build))ms"
        print(report)
        if LatencyLimits.enforced {
            #expect(edit < .milliseconds(16), "\(report)")
            #expect(longest < .milliseconds(100), "\(report)")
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

        let watch = StallWatch()
        let watching = Task { await watch.run() }
        try await Task.sleep(for: .milliseconds(50))
        watch.longest = .zero

        // The questions of a listener who types a genre into an open condition.
        var slowest = Duration.zero
        for text in ["", "s", "st", "sty", "styl", "style", "style 1", "style 12"] {
            for joining in [nil, 0] {
                let start = clock.now
                let choices = try #require(await library.filterChoices(in: .genres, narrowing: text, joining: joining))
                slowest = max(slowest, clock.now - start)
                #expect(!choices.isEmpty)
            }
        }
        try await Task.sleep(for: .milliseconds(5))
        watching.cancel()

        let report =
            "FILTER-SPEED counts songs=\(songs.count) genres=400"
            + " slowest-answer=\(SearchSpeedTests.milliseconds(slowest))ms"
            + " longest-main-stall=\(SearchSpeedTests.milliseconds(watch.longest))ms"
            + " tags-ready=\(SearchSpeedTests.milliseconds(tags))ms"
        print(report)
        if LatencyLimits.enforced {
            #expect(slowest < .milliseconds(100), "\(report)")
            #expect(watch.longest < .milliseconds(50), "\(report)")
        }
    }
}
