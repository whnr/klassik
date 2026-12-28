import Foundation
import Testing

@testable import Klassik

@MainActor
struct JSONFileTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var url: URL { root.appending(path: "folder/file.json") }

    @MainActor
    private final class Failures {
        var errors: [any Error] = []
    }

    private func clean() { try? FileManager.default.removeItem(at: root) }

    @Test func aFileThatDoesNotExistIsNoFailure() throws {
        #expect(try JSONFile.read([Int].self, from: url) == nil)
        try JSONFile.remove(url)
    }

    @Test func aWriteMakesTheFolderAndReplacesTheFile() throws {
        defer { clean() }
        try JSONFile.write([1], to: url)
        try JSONFile.write([2], to: url)
        #expect(try JSONFile.read([Int].self, from: url) == [2])
        try JSONFile.remove(url)
        #expect(try JSONFile.read([Int].self, from: url) == nil)
    }

    /// Every file of an installation holds its dates as seconds since 2001, the form of a plain `JSONEncoder`.
    @Test func theFormOfAFileStays() throws {
        defer { clean() }
        try JSONFile.write(["date": Date(timeIntervalSinceReferenceDate: 700_000_000)], to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == #"{"date":700000000}"#)
    }

    /// The app cannot tell whether a file is in a closed folder, so it must not take the file for a missing one.
    @Test func aFileThatTheAppCannotReachIsAFailure() throws {
        let folder = url.deletingLastPathComponent().path(percentEncoded: false)
        defer { clean() }
        try JSONFile.write([1], to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder)
        // It runs before `clean`, which needs the folder open.
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
        #expect(throws: CocoaError.self) { try JSONFile.read([Int].self, from: url) }
        #expect(throws: CocoaError.self) { try JSONFile.remove(url) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
        #expect(try JSONFile.read([Int].self, from: url) == [1])
    }

    @Test func aDamagedFileThrowsAndStays() throws {
        defer { clean() }
        try JSONFile.write(to: url) { Data("damaged".utf8) }
        #expect(throws: DecodingError.self) { try JSONFile.read([Int].self, from: url) }
        #expect(try String(contentsOf: url, encoding: .utf8) == "damaged")
    }

    @Test func aFailedWriteThrowsAndKeepsTheOldFile() throws {
        defer { clean() }
        try JSONFile.write([1.0], to: url)
        // JSON has no infinite number.
        #expect(throws: EncodingError.self) { try JSONFile.write([Double.infinity], to: url) }
        #expect(try JSONFile.read([Double].self, from: url) == [1])
    }

    /// The first value takes far longer to encode than the last one.
    @Test func theLastOfSeveralFastWritesStays() async throws {
        defer { clean() }
        let file = JSONFileWriter(url)
        file.write(Array(0..<200_000))
        for number in 0..<10 { file.write([number]) }
        await file.last?.value
        #expect(try JSONFile.read([Int].self, from: url) == [9])
    }

    @Test func aRemovedFileDoesNotComeBack() async throws {
        defer { clean() }
        let file = JSONFileWriter(url)
        file.write(Array(0..<200_000))
        file.remove()
        await file.last?.value
        #expect(try JSONFile.read([Int].self, from: url) == nil)
        file.remove()
        file.write([1])
        await file.last?.value
        #expect(try JSONFile.read([Int].self, from: url) == [1])
    }

    @Test func aFailureReachesTheCallerAndTheNextStepRuns() async throws {
        defer { clean() }
        // A folder at the place of the file refuses the write.
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let failures = Failures()
        let file = JSONFileWriter(url)
        file.write([1]) { failures.errors.append($0) }
        await file.last?.value
        #expect(failures.errors.count == 1)
        file.remove { failures.errors.append($0) }
        file.write([2]) { failures.errors.append($0) }
        await file.last?.value
        #expect(failures.errors.count == 1)
        #expect(try JSONFile.read([Int].self, from: url) == [2])
    }
}
