import Foundation

/// The track files on the device, in two folders. The cache holds what played, and Downloads holds what the listener
/// keeps. A track has the same file name in both.
struct TrackFiles {
    struct Stored {
        var url: URL
        var id: String
        var size: Int64
        var date: Date
        var isPartial: Bool { url.pathExtension == "partial" }
    }

    let cache: URL
    let downloads: URL

    func cached(_ song: Song) -> URL { cache.appending(path: Self.name(id: song.id, suffix: song.suffix)) }

    func downloaded(_ song: Song) -> URL { downloads.appending(path: Self.name(id: song.id, suffix: song.suffix)) }

    /// The complete file of a track, a download before the cache. It touches nothing, so a lookup never changes the
    /// order in which the cache drops files.
    func complete(id: String, suffix: String?) -> URL? {
        let name = Self.name(id: id, suffix: suffix)
        return [downloads, cache].map { $0.appending(path: name) }.first { Self.exists($0) }
    }

    func complete(_ song: Song) -> URL? { complete(id: song.id, suffix: song.suffix) }

    /// The complete file of a track for playback. The cache then drops it last.
    func fileToPlay(_ song: Song) -> URL? {
        guard let file = complete(song) else { return nil }
        if file == cached(song) {
            // The modification date tells the cache which file was played last. Without it, the file only leaves
            // earlier.
            try? FileManager.default.setAttributes(
                [.modificationDate: Date.now], ofItemAtPath: file.path(percentEncoded: false))
        }
        return file
    }

    /// Puts a cached track into Downloads too. False when neither folder has the track.
    @discardableResult
    func keep(_ song: Song) throws -> Bool {
        let target = downloaded(song)
        if Self.exists(target) { return true }
        let source = cached(song)
        guard Self.exists(source) else { return false }
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        // A copy keeps the cache file: the track may still play, and a later download of the same recording must
        // find it there.
        try FileManager.default.copyItem(at: source, to: target)
        return true
    }

    /// Every file of a folder, also the partial ones.
    func stored(in folder: URL) -> [Stored] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        // A folder that does not exist yet holds no files.
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return urls.map { url in
            // A file that left since the listing counts as empty.
            let values = try? url.resourceValues(forKeys: Set(keys))
            var track = url.pathExtension == "partial" ? url.deletingPathExtension() : url
            // A transfer owns its path until its last decoder closes, including after a replacement starts.
            if url.pathExtension == "partial", UUID(uuidString: track.pathExtension) != nil {
                track = track.deletingPathExtension()
            }
            return Stored(
                url: url, id: track.deletingPathExtension().lastPathComponent, size: Int64(values?.fileSize ?? 0),
                date: values?.contentModificationDate ?? .distantPast)
        }
    }

    func remove(from folder: URL, where isUnneeded: (Stored) -> Bool) {
        for file in stored(in: folder) where isUnneeded(file) { remove(file) }
    }

    func remove(_ file: Stored) {
        // A file that stays costs only space, and the next scan counts it.
        try? FileManager.default.removeItem(at: file.url)
    }

    static func size(of url: URL) -> Int64 {
        // A file that left since the lookup counts as empty.
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    private static func name(id: String, suffix: String?) -> String { "\(id).\(suffix ?? "mp3")" }
}
