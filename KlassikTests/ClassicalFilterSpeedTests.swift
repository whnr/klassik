import Foundation
import Testing

@testable import Klassik

/// Times an edit of the classical filter on a library of realistic size: 32,000 tracks on 4,000 albums, half of them
/// classical. The run prints the numbers. Only the measure job sets limits, because other tests share the main actor.
@MainActor
struct ClassicalFilterSpeedTests {
    /// Looks at the clock on the main actor once in a millisecond. A long gap means that something held the actor.
    @MainActor
    final class StallWatch {
        var longest = Duration.zero
        var gaps: [FilterProbe.Span] = []
        var longestCPU: UInt64 = 0

        func run() async {
            let clock = ContinuousClock()
            var last = clock.now
            var previous = FilterProbe.begin()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1))
                let now = clock.now
                let current = FilterProbe.begin()
                if let current, let previous {
                    gaps.append(FilterProbe.Span(name: "watch", start: previous, end: current))
                    longestCPU = max(longestCPU, current.cpu - previous.cpu)
                    filter_probe_heartbeat()
                }
                previous = current
                longest = max(longest, now - last)
                last = now
            }
        }
    }

    @Test func anEditDoesNotHoldTheMainActor() async throws {
        let reportURL = URL.documentsDirectory.appending(path: "filter-probe.log")
        try Data().write(to: reportURL)
        try Data().write(to: URL.documentsDirectory.appending(path: "filter-threads.log"))
        let reportFile = try FileHandle(forWritingTo: reportURL)
        // Each trial writes its data before the next trial starts.
        defer { try? reportFile.close() }
        for trial in 1...20 {
            let build = try await measure(trial: trial, control: nil, reportFile: reportFile)
            _ = try await measure(trial: trial, control: build, reportFile: reportFile)
        }
    }

    private func measure(trial: Int, control: Duration?, reportFile: FileHandle) async throws -> Duration {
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
        FilterProbe.spans = []
        FilterProbe.active = true
        FilterProbe.utilityBuild = trial.isMultiple(of: 2)
        let kind = control == nil ? "edit" : "control"
        let threadReport = URL.documentsDirectory.appending(path: "filter-threads.log").path
        try #require(filter_probe_start() == 0)
        var sampling = true
        defer {
            if sampling { _ = filter_probe_stop(threadReport, Int32(trial), kind) }
            FilterProbe.active = false
            FilterProbe.utilityBuild = false
        }
        let watching = Task { await watch.run() }
        defer { watching.cancel() }
        // The first look of the watch must not fall into the build.
        try await Task.sleep(for: .milliseconds(50))
        watch.longest = .zero
        watch.longestCPU = 0
        watch.gaps.removeAll(keepingCapacity: true)
        FilterProbe.spans.removeAll(keepingCapacity: true)

        let start = clock.now
        let edit: Duration
        if let control {
            edit = .zero
            try await Task.sleep(for: control)
        } else {
            edit = clock.measure { library.filter = ClassicalFilter([[.hasWork]]) }
            // The edit returns before the index changes, on any machine.
            #expect(library.indexVersion == version)
            if FilterProbe.utilityBuild {
                // A direct Task.value wait would let the main actor escalate the utility build.
                let build = library.filterBuild
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    _ = Task.detached(priority: .utility) {
                        await build?.value
                        continuation.resume()
                    }
                }
            } else {
                await library.filterBuild?.value
            }
        }
        let build = clock.now - start
        try await Task.sleep(for: .milliseconds(5))
        watching.cancel()
        let longest = watch.longest
        let stopResult = filter_probe_stop(threadReport, Int32(trial), kind)
        sampling = false
        try #require(stopResult == 0)
        FilterProbe.active = false
        await watching.value
        withExtendedLifetime(model) {}
        let variant = FilterProbe.utilityBuild ? "utility-waiter" : "userInitiated-await"
        let prefix = "FILTER-PROBE trial=\(trial) kind=\(kind) variant=\(variant)"
        var lines: [String] = []
        for span in FilterProbe.spans {
            lines.append("\(prefix) phase=\(span.name) start=\(span.start.wall) end=\(span.end.wall) cpu-ns=\(span.cpu)")
        }
        let maxGap = watch.gaps.max { $0.wall < $1.wall }
        for gap in watch.gaps where gap.wall >= 10_000_000 || gap.start.wall == maxGap?.start.wall {
            let overlaps = FilterProbe.spans.filter { $0.start.wall < gap.end.wall && $0.end.wall > gap.start.wall }
            lines.append(
                "\(prefix) gap-start=\(gap.start.wall) gap-end=\(gap.end.wall) wall-ns=\(gap.wall)"
                    + " cpu-ns=\(gap.cpu) phases=\(overlaps.map(\.name).joined(separator: ","))")
        }
        if control == nil {
            #expect(library.indexVersion == version + 1)
            #expect(library.totals.albums == 4000)
        } else {
            #expect(library.indexVersion == version)
            #expect(library.totals.albums == 2000)
        }

        let report =
            "\(prefix) FILTER-SPEED songs=\(songs.count) edit=\(SearchSpeedTests.milliseconds(edit))ms"
            + " longest-main-stall=\(SearchSpeedTests.milliseconds(longest))ms"
            + " longest-main-cpu=\(Double(watch.longestCPU) / 1_000_000)ms"
            + " index-ready=\(SearchSpeedTests.milliseconds(build))ms"
        lines.append(report)
        let output = lines.joined(separator: "\n") + "\n"
        try reportFile.write(contentsOf: Data(output.utf8))
        print(output)
        if control == nil && LatencyLimits.enforced {
            #expect(edit < .milliseconds(16), "\(report)")
            #expect(longest < .milliseconds(100), "\(report)")
            #expect(watch.longestCPU < 100_000_000, "\(report)")
        }
        return build
    }
    /// The counts of the picker on the same library with 400 genres. Each answer reads every album for every genre.
    @Test(.disabled("The draft probe measures only filter edits."))
    func theCountsDoNotHoldTheMainActor() async throws {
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
