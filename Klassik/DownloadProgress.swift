import Foundation

/// URLSession delivers bytes outside the main actor. Downloads read these counts without moving audio files.
final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    struct Bytes: Sendable {
        var received: Int64
        var expected: Int64?
    }

    private let lock = NSLock()
    private var counts: [String: Bytes] = [:]
    private let songID: String?

    init(songID: String? = nil) { self.songID = songID }

    func update(_ songID: String, received: Int64, expected: Int64) {
        lock.lock()
        counts[songID] = Bytes(received: received, expected: expected > 0 ? expected : nil)
        lock.unlock()
    }

    func snapshot(_ songID: String) -> Bytes? {
        lock.lock()
        defer { lock.unlock() }
        return counts[songID]
    }

    func remove(_ songID: String) {
        lock.lock()
        counts[songID] = nil
        lock.unlock()
    }

    func clear() {
        lock.withLock { counts.removeAll() }
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let id = songID ?? downloadTask.taskDescription else { return }
        update(id, received: totalBytesWritten, expected: totalBytesExpectedToWrite)
    }

    // The async download call owns the temporary file; this delegate only counts bytes.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    }
}
