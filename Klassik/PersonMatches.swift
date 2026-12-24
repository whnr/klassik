/// The people that Choose Person offers for a tag: the current match, then what a live Wikidata search finds.
struct PersonMatches: Equatable {
    /// The match of the page when the sheet opened.
    var current: PersonMatch?
    /// Nil until the search answers.
    var found: [PersonMatch]?

    /// The current match leads, also when the search does not find it.
    var offered: [PersonMatch] {
        guard let current else { return found ?? [] }
        guard let found else { return [current] }
        return [found.first { $0.qid == current.qid } ?? current] + found.filter { $0.qid != current.qid }
    }

    /// More names cannot load. Stay Offline and a silent server do not count, because the search asks Wikidata.
    func needsInternet(on network: ServerConnection.Network) -> Bool {
        found == nil && !network.satisfied
    }
}
