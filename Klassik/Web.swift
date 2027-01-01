import Foundation

/// A web request for facts or pictures: the request, its answer and its failure. MusicBrainz, Wikidata, Wikipedia
/// and Commons all use it. Each source keeps its own pace, because their rules differ.
enum Web {
    typealias Fetch = @Sendable (URLRequest) async throws -> Response

    enum Failure: Error, Equatable { case http(Int) }

    struct Response: Sendable {
        var data: Data
        var status: Int
        /// The seconds of a Retry-After header.
        var retryAfter: Double?
        var rateLimitZone: String?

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
        let retryAfter = Web.retryAfter(http?.value(forHTTPHeaderField: "Retry-After"))
        return Response(
            data: data, status: http?.statusCode ?? 0, retryAfter: retryAfter,
            rateLimitZone: http?.value(forHTTPHeaderField: "x-ratelimit-zone"))
    }

    /// Retry-After can be a number of seconds or an HTTP date.
    static func retryAfter(_ header: String?, now: Date = .now) -> Double? {
        guard let header else { return nil }
        if let seconds = Double(header) { return seconds }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return format.date(from: header).map { max(0, $0.timeIntervalSince(now)) }
    }

    /// The sentence for a failed lookup. The passes ask again without the listener.
    static func lookupErrorText(_ error: Error) -> String {
        if isConnectionFailure(error) {
            return L("The lookup needs an internet connection. Klassik tries again by itself.")
        }
        return L("The lookup service is unavailable. Klassik tries again by itself.")
    }

    static func isConnectionFailure(_ error: Error) -> Bool {
        let offline: Set<URLError.Code> = [
            .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff,
        ]
        return (error as? URLError).map { offline.contains($0.code) } ?? false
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
        return url.host() == "musicbrainz.org"
            ? "Klassik/\(version) ( https://github.com/whnr/klassik )"
            : "Klassik/\(version) (https://github.com/whnr/klassik) person-facts bot"
    }
}
