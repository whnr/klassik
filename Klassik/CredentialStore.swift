import Foundation
import Security

/// Keeps the server URL and username in UserDefaults and the password in the Keychain. It also knows every account that
/// signed in on this iPhone.
struct CredentialStore {
    var defaults: UserDefaults = .standard

    static let serverService = "de.whnr.klassik.server"
    var service = CredentialStore.serverService

    func load() -> ServerCredentials? {
        guard let url = defaults.url(forKey: Setting.serverURL.rawValue),
            let username = defaults.string(forKey: Setting.serverUsername.rawValue),
            let password = Self.readPassword(account: username, service: service)
        else { return nil }
        return ServerCredentials(url: url, username: username, password: password)
    }

    func save(_ credentials: ServerCredentials) throws {
        remember(credentials)
        try Self.writePassword(credentials.password, account: credentials.username, service: service)
        defaults.set(credentials.url, forKey: Setting.serverURL.rawValue)
        defaults.set(credentials.username, forKey: Setting.serverUsername.rawValue)
    }

    func clear() {
        if let username = defaults.string(forKey: Setting.serverUsername.rawValue) {
            SecItemDelete(Self.query(account: username, service: service) as CFDictionary)
        }
        defaults.removeObject(forKey: Setting.serverURL.rawValue)
        defaults.removeObject(forKey: Setting.serverUsername.rawValue)
    }

    static func deleteAllPasswords(service: String = serverService) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    // MARK: Known accounts

    /// An account that signed in here. Sign-out and an update keep it: a later build can hold another login of the
    /// sample server, or none, and that account still gets no write.
    private struct Account: Codable {
        var url: URL
        var username: String
        var isSample: Bool

        var login: ServerCredentials {
            ServerCredentials(url: url, username: username, password: "", isSample: isSample)
        }
    }

    private var accounts: [Account] {
        // Only `remember` writes this list, so it always decodes. Without a list no account is known yet.
        defaults.data(forKey: Setting.accounts.rawValue)
            .flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? []
    }

    func remember(_ login: ServerCredentials) {
        var accounts = accounts.filter { !$0.login.isSameAccount(as: login) }
        accounts.append(Account(url: login.url, username: login.username, isSample: login.isSample))
        // Plain values always encode.
        if let data = try? JSONEncoder().encode(accounts) { defaults.set(data, forKey: Setting.accounts.rawValue) }
    }

    /// Sign-out keeps the known accounts, and Delete All Data removes their preference domain.
    var hasStoredAccounts: Bool { defaults.data(forKey: Setting.accounts.rawValue) != nil }

    func forgetAccounts() { defaults.removeObject(forKey: Setting.accounts.rawValue) }

    /// The login as this iPhone knows its account. A known account keeps the address of its first sign-in, because the
    /// address is a part of the key of its data. `sample` is the login that the build holds.
    func recognized(_ login: ServerCredentials, sample: ServerCredentials?) -> ServerCredentials {
        var login = login
        let known = accounts.map(\.login)
        if let same = known.first(where: { $0.isSameAccount(as: login) }) { login.url = same.url }
        let samples = known.filter(\.isSample) + [sample].compactMap { $0 }
        login.isSample = samples.contains { login.opensSample($0) }
        return login
    }

    struct KeychainError: LocalizedError {
        var status: OSStatus
        var errorDescription: String? { L("Could not save the password in the Keychain (status \(status)).") }
    }

    private static func query(account: String, service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func readPassword(account: String, service: String) -> String? {
        var query = query(account: account, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func writePassword(_ password: String, account: String, service: String) throws {
        SecItemDelete(query(account: account, service: service) as CFDictionary)
        var item = query(account: account, service: service)
        item[kSecValueData as String] = Data(password.utf8)
        // Playback continues while the phone is locked, so later requests must reach the password.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}
