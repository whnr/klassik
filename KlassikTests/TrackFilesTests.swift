import Foundation
import Testing

@testable import Klassik

/// The music of an existing installation stays where it is and stays readable.
@MainActor
struct TrackFilesTests {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    var files: TrackFiles {
        TrackFiles(cache: root.appending(path: "tracks"), downloads: root.appending(path: "downloads"))
    }

    func song(_ id: String, suffix: String? = "flac") -> Song { Song(id: id, title: id, suffix: suffix) }

    func write(_ text: String, to path: String) throws {
        let file = root.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    func text(_ path: String) throws -> String { try String(contentsOf: root.appending(path: path), encoding: .utf8) }

    func clean() { try? FileManager.default.removeItem(at: root) }

    @Test func aDownloadWinsOverTheCache() throws {
        defer { clean() }
        #expect(files.complete(song("a")) == nil)
        try write("cache", to: "tracks/a.flac")
        #expect(files.complete(song("a")) == files.cached(song("a")))
        try write("download", to: "downloads/a.flac")
        #expect(files.complete(song("a")) == files.downloaded(song("a")))
        try write("no suffix", to: "tracks/b.mp3")
        #expect(files.complete(song("b", suffix: nil)) == root.appending(path: "tracks/b.mp3"))
    }

    @Test func aPartialFileIsNeverComplete() throws {
        defer { clean() }
        let partial = "a.flac.\(UUID().uuidString).partial"
        try write("half", to: "tracks/\(partial)")
        #expect(files.complete(song("a")) == nil)
        #expect(try !files.keep(song("a")))
        let stored = files.stored(in: files.cache)
        #expect(stored.map(\.id) == ["a"])
        #expect(stored.map(\.isPartial) == [true])
        #expect(stored.map(\.size) == [4])
    }

    @Test func keepingATrackCopiesTheCacheAndNeverReplacesADownload() throws {
        defer { clean() }
        #expect(try !files.keep(song("a")))
        try write("first", to: "tracks/a.flac")
        #expect(try files.keep(song("a")))
        #expect(try text("downloads/a.flac") == "first")
        #expect(try text("tracks/a.flac") == "first")
        try write("second", to: "tracks/a.flac")
        #expect(try files.keep(song("a")))
        #expect(try text("downloads/a.flac") == "first")
    }

    @Test func aSecondPublicationKeepsTheFirstCompleteFile() throws {
        defer { clean() }
        try write("first", to: "downloads/a.flac")
        let missing = root.appending(path: "missing")
        try files.publish(missing, to: files.downloaded(song("a")))
        #expect(try text("downloads/a.flac") == "first")
    }

    /// Opens a store on the folders of an installation, with the system session of `background`.
    private func open(_ background: BackgroundDownloads? = nil) throws -> TrackStore {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        var load: TrackStore.BackgroundLoad?
        if let background { load = { song, server in try await background.load(song.id, from: server) } }
        return TrackStore(
            cacheFolder: files.cache, downloadFolder: files.downloads, defaults: defaults,
            fetch: { _, _ in throw SubsonicError.http(status: 500) }, background: load)
    }

    /// The names of the files and the keys of the list are those on the phones of the listeners.
    @Test func anExistingInstallationKeepsItsMusic() async throws {
        defer { clean() }
        try write("cached", to: "tracks/c1.flac")
        try write("kept", to: "downloads/d1.flac")
        try write(
            #"[{"id":"r1","title":"Work","detail":"Album","songIDs":["d1"],"bytes":4,"date":700000000}]"#,
            to: "downloads.json")
        let store = try open()
        #expect(store.downloads.map(\.id) == ["r1"])
        #expect(store.downloads.first?.date == Date(timeIntervalSinceReferenceDate: 700_000_000))
        #expect(store.offline == ["c1", "d1"])
        #expect(store.cacheBytes == 6)
        #expect(store.downloadBytes == 4)
        let server = InMemoryServer()
        #expect(try await store.file(for: song("c1"), client: server) == files.cached(song("c1")))
        #expect(try await store.file(for: song("d1"), client: server) == files.downloaded(song("d1")))
    }

    /// The system ends a transfer while the app is gone. The next launch lists the recording without a request.
    @Test func aTransferThatEndedWhileTheAppWasGoneArrives() async throws {
        defer { clean() }
        struct Pending: Codable {
            var recording: WorkIndex.Recording
            var title: String
        }
        let recording = WorkIndex.Recording(id: "r1", album: "Album", songs: [song("a")])
        let pending = try JSONEncoder().encode([Pending(recording: recording, title: "Work")])
        try write(String(decoding: pending, as: UTF8.self), to: "pending-downloads.json")
        let server = InMemoryServer()
        try write("bytes", to: "incoming/\(BackgroundDownloads.key("a", of: server))")
        let store = try open(
            BackgroundDownloads(identifier: "test.\(UUID().uuidString)", staging: root.appending(path: "incoming")))
        #expect(store.progress["r1"] == 0)
        store.resumeDownloads(client: server)
        for _ in 0..<500 where store.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.downloads.map(\.id) == ["r1"])
        #expect(store.failures.isEmpty)
        #expect(try text("downloads/a.flac") == "bytes")
        #expect(store.progress.isEmpty)
    }
}
