import Foundation
import Testing

@testable import Klassik

@MainActor
struct DownloadJobTests {
    @Test func theJobKeepsCachedTracksBeforeItsFirstLoadAndRestarts() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = TrackFiles(cache: root.appending(path: "cache"), downloads: root.appending(path: "downloads"))
        let first = Song(id: "a", title: "A", suffix: "mp3")
        let cached = Song(id: "b", title: "B", suffix: "mp3")
        try FileManager.default.createDirectory(at: files.cache, withIntermediateDirectories: true)
        try Data([1]).write(to: files.cached(cached))
        let recording = WorkIndex.Recording(id: "r1", album: "Album", songs: [first, cached])
        let job = DownloadJob(
            recording: recording, files: files,
            load: { _, _ in
                #expect(FileManager.default.fileExists(atPath: files.downloaded(cached).path()))
                throw CocoaError(.fileWriteOutOfSpace)
            },
            sharesTransfer: { _ in false }, transfer: { _ in fatalError("No shared transfer") })
        var ended = false
        var restarted = false
        job.start(
            kept: {}, arrived: { _ in },
            finished: { result in
                do {
                    try result.get()
                    Issue.record("Expected a failed load")
                } catch {
                    #expect(error.isFullDevice)
                }
                ended = true
            })
        job.requestRestart { restarted = true }
        for _ in 0..<500 where !restarted { try await Task.sleep(for: .milliseconds(10)) }
        #expect(ended)
        #expect(restarted)
        #expect(job.load(for: "a") == nil)
    }

    @Test func aParallelLoadCanBeFoundWhileTheJobWaitsForIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = TrackFiles(cache: root.appending(path: "cache"), downloads: root.appending(path: "downloads"))
        let songs = ["a", "b"].map { Song(id: $0, title: $0, suffix: "mp3") }
        let recording = WorkIndex.Recording(id: "r1", album: "Album", songs: songs)
        var waiting: CheckedContinuation<Void, Never>?
        var ended = false
        let job = DownloadJob(
            recording: recording, files: files,
            load: { song, target in
                if song.id == "b" { await withCheckedContinuation { waiting = $0 } }
                try FileManager.default.createDirectory(at: files.downloads, withIntermediateDirectories: true)
                try Data([1]).write(to: target)
            },
            sharesTransfer: { _ in false }, transfer: { _ in fatalError("No shared transfer") })
        job.start(
            kept: {}, arrived: { _ in },
            finished: { result in
                if case .failure(let error) = result { Issue.record("Unexpected failure: \(error)") }
                ended = true
            })
        for _ in 0..<500 where waiting == nil { try await Task.sleep(for: .milliseconds(10)) }
        let continuation = try #require(waiting)
        let load = job.load(for: "b")
        continuation.resume()
        #expect(load != nil)
        _ = try await load?.value
        for _ in 0..<500 where !ended { try await Task.sleep(for: .milliseconds(10)) }
        #expect(ended)
        #expect(job.load(for: "b") == nil)
    }
}
