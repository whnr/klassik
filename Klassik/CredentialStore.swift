import Foundation
import Security

/// Keeps the server URL and username in UserDefaults and the password in the Keychain. It also knows every account that
/// signed in on this iPhone.
struct CredentialStore {
    var defaults: UserDefaults = .standard

    private static let urlKey = "server.url"
    private static let usernameKey = "server.username"
    private static let accountsKey = "server.accounts"
    private static let service = "de.whnr.klassik.server"

    func load() -> ServerCredentials? {
        guard let url = defaults.url(forKey: Self.urlKey),
            let username = defaults.string(forKey: Self.usernameKey),
            let password = Self.readPassword(account: username)
        else { return nil }
        return ServerCredentials(url: url, username: username, password: password)
    }

    func save(_ credentials: ServerCredentials) throws {
        remember(credentials)
        try Self.writePassword(credentials.password, account: credentials.username)
        defaults.set(credentials.url, forKey: Self.urlKey)
        defaults.set(credentials.username, forKey: Self.usernameKey)
    }

    func clear() {
        if let username = defaults.string(forKey: Self.usernameKey) {
            SecItemDelete(Self.query(account: username) as CFDictionary)
        }
        defaults.removeObject(forKey: Self.urlKey)
        defaults.removeObject(forKey: Self.usernameKey)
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
        defaults.data(forKey: Self.accountsKey).flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? []
    }

    func remember(_ login: ServerCredentials) {
        var accounts = accounts.filter { !$0.login.isSameAccount(as: login) }
        accounts.append(Account(url: login.url, username: login.username, isSample: login.isSample))
        // Plain values always encode.
        if let data = try? JSONEncoder().encode(accounts) { defaults.set(data, forKey: Self.accountsKey) }
    }

    func forgetAccounts() { defaults.removeObject(forKey: Self.accountsKey) }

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

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func readPassword(account: String) -> String? {
        var query = query(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func writePassword(_ password: String, account: String) throws {
        SecItemDelete(query(account: account) as CFDictionary)
        var item = query(account: account)
        item[kSecValueData as String] = Data(password.utf8)
        // Playback continues while the phone is locked, so later requests must reach the password.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}
