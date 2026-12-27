import Foundation

/// A web request for facts or pictures: the request, its answer and its failure. MusicBrainz, Wikidata, Wikipedia
/// and Commons all use it. Each source keeps its own pace, because their rules differ (ADRs 0011 and 0042).
enum Web {
    typealias Fetch = @Sendable (URLRequest) async throws -> Response

    enum Failure: Error, Equatable { case http(Int) }

    struct Response: Sendable {
        var data: Data
        var status: Int
        /// The seconds of a Retry-After header.
        var retryAfter: Double?

        var isSuccess: Bool { (200..<300).contains(status) }

        /// The data of a success. Any other status throws.
        func body() throws -> Data {
            guard isSuccess else { throw Failure.http(status) }
            return data
        }
    }

    static let network: Fetch = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        let retryAfter = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
        return Response(data: data, status: http?.statusCode ?? 0, retryAfter: retryAfter)
    }

    /// The host decides the User-Agent, so no source can send the wrong one.
    static func request(_ url: URL, accept: String? = nil, timeout: TimeInterval = 60) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(userAgent(for: url), forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        return request
    }

    /// MusicBrainz and Wikimedia ask for the client, its version and a contact. Wikimedia also asks for "bot".
    private static func userAgent(for url: URL) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return url.host() == MusicBrainz.base.host()
            ? "Klassik/\(version) ( https://github.com/whnr/klassik )"
            : "Klassik/\(version) (https://github.com/whnr/klassik) person-facts bot"
    }
}
