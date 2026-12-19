import Foundation
import Testing

@testable import Klassik

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@MainActor
struct OfflineConnectionTests {
    private func client(_ access: ServerAccess, host: String) -> SubsonicClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OfflineProbeProtocol.self]
        return SubsonicClient(
            credentials: ServerCredentials(url: URL(string: "https://\(host)")!, username: "joe", password: "x"),
            session: URLSession(configuration: configuration), access: access)
    }

    @Test func stayOfflineBlocksExistingClientsUntilTheChoiceEnds() async throws {
        let access = ServerAccess()
        let host = "\(UUID().uuidString).test"
        let client = client(access, host: host)
        access.staysOffline = true
        await #expect(throws: URLError.self) { try await client.get("ping") }
        #expect(OfflineProbeProtocol.count(host) == 0)
        access.staysOffline = false
        _ = try await client.get("ping")
        #expect(OfflineProbeProtocol.count(host) == 1)
        #expect(access.trouble == nil)
    }

    @Test func aPullMakesOneAttemptAndKeepsTheOfflineChoice() async throws {
        let access = ServerAccess()
        access.staysOffline = true
        let host = "timeout-\(UUID().uuidString).test"
        let client = client(access, host: host)
        await #expect(throws: URLError.self) { try await client.probe() }
        #expect(OfflineProbeProtocol.count(host) == 1)
        #expect(access.staysOffline)
        #expect(access.trouble == .unreachable)
    }

    @Test func theLineGoesWhenTheServerAnswers() async throws {
        let access = ServerAccess()
        await #expect(throws: URLError.self) {
            try await client(access, host: "timeout-\(UUID().uuidString).test").probe()
        }
        #expect(OfflineState(dataMode: .normal, trouble: access.trouble, staysOffline: false).isOffline)
        try await client(access, host: "\(UUID().uuidString).test").probe()
        #expect(OfflineState(dataMode: .normal, trouble: access.trouble, staysOffline: false) == .online)
    }

    @Test func aLoginPageIsNotAServerAnswer() async {
        let access = ServerAccess()
        await #expect(throws: SubsonicError.notSubsonic) {
            try await client(access, host: "login-\(UUID().uuidString).test").probe()
        }
        #expect(access.trouble == .unreachable)
    }
}

private final class OfflineProbeProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var counts: [String: Int] = [:]

    static func count(_ host: String) -> Int { lock.withLock { counts[host, default: 0] } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url!.host!
        Self.lock.withLock { Self.counts[host, default: 0] += 1 }
        if host.hasPrefix("timeout-") {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let text =
            host.hasPrefix("login-")
            ? "<html>Sign in to Wi-Fi</html>"
            : #"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
