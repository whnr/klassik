import Foundation

/// The app owns these directories, its preferences domain and its Keychain service.
struct DeviceDataReset {
    struct Loss: Equatable {
        var notes = 0
        var plays = 0
        var incomplete = false
    }

    var support: URL = .applicationSupportDirectory
    var caches: URL = .cachesDirectory
    var temporary: URL = .temporaryDirectory
    var documents: URL = .documentsDirectory
    var defaults: UserDefaults = .standard
    var domain: String = Bundle.main.bundleIdentifier ?? "de.whnr.klassik"
    var deletePasswords: @Sendable () throws -> Void = { try CredentialStore.deleteAllPasswords() }
    var cookies: HTTPCookieStorage = .shared
    var urlCache: URLCache = .shared
    var remove: @Sendable (URL) throws -> Void = { try JSONFile.remove($0) }

    private var marker: URL { support.appending(path: "delete-all-data.json") }

    /// The marker must reach the device before any data leaves it.
    func begin() throws {
        try JSONFile.write(true, to: marker)
    }

    func isPending() throws -> Bool {
        try JSONFile.read(from: marker, json: { _ in true }) != nil
    }

    @MainActor func loss() -> Loss {
        var loss = Loss()
        let listeners = support.appending(path: DeviceStore.folder.lastPathComponent)
        do {
            for file in try Self.contents(of: listeners) where file.pathExtension == "json" {
                do {
                    guard let data = try JSONFile.read(DeviceStore.Data.self, from: file) else { continue }
                    loss.notes += data.notes.values.reduce(0) { $0 + $1.count }
                    loss.notes += data.unplaced.flatMap(\.movements).reduce(0) { $0 + ($1.notes?.count ?? 0) }
                } catch {
                    loss.incomplete = true
                }
            }
        } catch {
            loss.incomplete = true
        }
        let plays = PlaybackHistory.unsentPlayCount(in: defaults)
        loss.plays = plays.count
        loss.incomplete = loss.incomplete || plays.incomplete
        return loss
    }

    var folders: [URL] { [support, caches, temporary, documents] }

    /// Idempotent. A failed step leaves the marker in place, including after termination.
    @MainActor func finish() async throws {
        let folders = folders
        let marker = marker
        let remove = remove
        let deletePasswords = deletePasswords
        let support = support
        let caches = caches
        await Self.deleteCookies(in: cookies)
        let urlCache = urlCache
        let removalError = await Task.detached(priority: .utility) { () -> (any Error)? in
            urlCache.removeAllCachedResponses()
            var firstError: (any Error)?
            for folder in folders {
                do {
                    for file in try Self.contents(of: folder) {
                        if folder == support, file.lastPathComponent == marker.lastPathComponent { continue }
                        // The background session daemon owns this directory.
                        if folder == caches, file.lastPathComponent == "com.apple.nsurlsessiond" { continue }
                        do {
                            try remove(file)
                        } catch {
                            firstError = firstError ?? error
                        }
                    }
                } catch {
                    firstError = firstError ?? error
                }
            }
            do {
                try deletePasswords()
            } catch {
                firstError = firstError ?? error
            }
            return firstError
        }.value
        // The entire app domain covers account-specific keys and future settings as well.
        defaults.removePersistentDomain(forName: domain)
        let preferencesRemoved =
            defaults.synchronize()
            && defaults.persistentDomain(forName: domain)?.isEmpty != false
        if let removalError { throw removalError }
        guard preferencesRemoved else { throw CocoaError(.fileWriteUnknown) }
        try remove(marker)
    }

    /// The cookie storage blocks its caller until its own thread answers, so the main thread stays out of it. The
    /// caller's wait would raise the priority of a task, but not of this queue.
    private static func deleteCookies(in cookies: HTTPCookieStorage) async {
        await withCheckedContinuation { (deleted: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                for cookie in cookies.cookies ?? [] { cookies.deleteCookie(cookie) }
                deleted.resume()
            }
        }
    }

    private static func contents(of folder: URL) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return []
        }
    }
}
