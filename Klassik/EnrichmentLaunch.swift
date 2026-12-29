import Foundation

extension Enrichment {
    /// UI tests pass MusicBrainz and Wikidata answers in `LaunchVariable.musicBrainzStub`, so the screen walk does not
    /// depend on the network. Release builds always ask the services.
    static func forLaunch(library: Library, isConnectionGood: @escaping @MainActor @Sendable () -> Bool) -> Enrichment {
        #if DEBUG
            if let json = LaunchVariable.musicBrainzStub.value,
                let bodies = try? JSONDecoder().decode([String: String].self, from: Data(json.utf8))
            {
                let fetch: Web.Fetch = { request in
                    let body = request.url.flatMap { bodies[stubKey($0)] }
                    return .init(data: Data((body ?? "").utf8), status: body == nil ? 404 : 200)
                }
                // Real request pacing keeps background work observable while XCTest waits for the refresh control to settle.
                let paced = LaunchArgument.paceLookups.isSet()
                // A pass that stands after its first request keeps the lookup line on the screen for the walk.
                let held = LaunchArgument.holdLookups.isSet()
                return Enrichment(
                    musicBrainz: MusicBrainz(
                        fetch: fetch, pacer: paced ? .musicBrainz : Pacer(interval: held ? 600 : 0)),
                    wikidata: Wikidata(fetch: fetch, pacer: paced ? .wikidata : Pacer(interval: 0)),
                    isConnectionGood: isConnectionGood, currentIndex: { library.index })
            }
        #endif
        return Enrichment(isConnectionGood: isConnectionGood, currentIndex: { library.index })
    }

    #if DEBUG
        /// "work/<id>", "work?<query>", "artist?<query>", "work?artist=<id>&offset=<n>", or
        /// "sparql?<MusicBrainz IDs, sorted, joined by commas>".
        nonisolated static func stubKey(_ url: URL) -> String {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            if url.host == "query.wikidata.org" {
                let ids = (value("query") ?? "").split(separator: "\"").filter { UUID(uuidString: String($0)) != nil }
                return "sparql?" + ids.map(String.init).sorted().joined(separator: ",")
            }
            let path = url.path.replacingOccurrences(of: "/ws/2/", with: "")
            if path.contains("/") { return path }
            if let artist = value("artist") { return "\(path)?artist=\(artist)&offset=\(value("offset") ?? "0")" }
            return path + (value("query").map { "?" + $0 } ?? "")
        }
    #endif
}
