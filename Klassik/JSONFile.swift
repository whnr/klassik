import Foundation
import os

/// The one way to read, write and remove a JSON file of the app. A failure goes to the app log and to the caller, so
/// a caller that has no place for it may drop it.
enum JSONFile {
    private static let log = Logger(subsystem: "de.whnr.klassik", category: "files")

    /// Nil when there is no file.
    static func read<Value: Decodable>(_ type: Value.Type, from url: URL) throws -> Value? {
        try read(from: url) { try JSONDecoder().decode(type, from: $0) }
    }

    /// For a caller that reads the JSON itself.
    static func read<Value>(from url: URL, json: (Data) throws -> Value) throws -> Value? {
        try logged("Reading", url) {
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch let error where isAbsence(error) {
                return nil
            }
            return try json(data)
        }
    }

    /// The old file stays whole until the new one is complete.
    static func write(_ value: some Encodable, to url: URL) throws {
        try write(to: url) { try JSONEncoder().encode(value) }
    }

    /// For a caller that makes the JSON itself.
    static func write(to url: URL, json: () throws -> Data) throws {
        try logged("Writing", url) {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try json().write(to: url, options: .atomic)
        }
    }

    /// A file that does not exist counts as removed.
    static func remove(_ url: URL) throws {
        try logged("Removing", url) {
            do {
                try FileManager.default.removeItem(at: url)
            } catch let error where isAbsence(error) {
                return
            }
        }
    }

    /// The step itself says that there is no file. `fileExists` is also false for a file that the app cannot reach.
    private static func isAbsence(_ error: any Error) -> Bool {
        let code = (error as? CocoaError)?.code
        return code == .fileNoSuchFile || code == .fileReadNoSuchFile
    }

    /// The log names the file and the code only: the text of a decoding error can hold data of the listener.
    private static func logged<Value>(_ step: String, _ url: URL, _ body: () throws -> Value) throws -> Value {
        do {
            return try body()
        } catch {
            let cause = error as NSError
            let text = "\(step) \(url.lastPathComponent) failed: \(cause.domain) \(cause.code)"
            log.error("\(text, privacy: .public)")
            throw error
        }
    }
}

extension URL {
    /// Keeps the folder out of the device backup, for files that a server can supply again.
    func excludeFromBackup() {
        var folder = self
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        // A failure only makes the backup larger.
        try? folder.setResourceValues(values)
    }
}

/// Writes one JSON file off the main thread. Each step waits for the one before, so an older value never replaces a
/// newer one, and a removed file does not come back.
@MainActor
final class JSONFileWriter {
    typealias Failed = @MainActor @Sendable (any Error) -> Void

    let url: URL
    /// The last step. It ends after every step before it.
    private(set) var last: Task<Void, Never>?
    private var retired = false

    init(_ url: URL) {
        self.url = url
    }

    /// `failed` runs before the next step starts. Without it, the app log alone holds the failure.
    func write(_ value: some Encodable & Sendable, failed: @escaping Failed = { _ in }) {
        let url = url
        enqueue(failed) { try JSONFile.write(value, to: url) }
    }

    func remove(failed: @escaping Failed = { _ in }) {
        let url = url
        enqueue(failed) { try JSONFile.remove(url) }
    }

    /// A late lookup can finish after the reset, but it can no longer publish.
    func retire() async {
        retired = true
        await last?.value
    }

    private func enqueue(_ failed: @escaping Failed, _ step: @escaping @Sendable () throws -> Void) {
        guard !retired else { return }
        last = Task.detached { [previous = last] in
            await previous?.value
            do { try step() } catch { await failed(error) }
        }
    }
}
