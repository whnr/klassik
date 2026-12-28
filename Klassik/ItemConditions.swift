import Foundation

extension Search {
    /// What the listener did with an item: a line of a list page or a card of a Library row.
    struct ItemState: Hashable, Sendable {
        var isFavourite = false
        var isHeard = false

        static let all = [false, true].flatMap { favourite in
            [false, true].map { ItemState(isFavourite: favourite, isHeard: $0) }
        }
    }
}

extension Search.Term {
    /// These two terms ask about the item itself, such as a composer or an album, not about one of its recordings.
    static let favourites = Search.Term(scope: nil, name: "Favourites")
    static let neverHeard = Search.Term(scope: nil, name: "Never heard")

    var asksItem: Bool { self == .favourites || self == .neverHeard }

    fileprivate func holds(for state: Search.ItemState) -> Bool {
        (self == .favourites && state.isFavourite) || (self == .neverHeard && !state.isHeard)
    }
}

extension [Search.Condition] {
    var askItem: Bool { contains { $0.terms.contains(where: \.asksItem) } }

    /// The value of the Filter setting of a page or a Library row: the only term, or how many there are.
    var settingValue: String {
        let terms = flatMap(\.terms)
        guard let first = terms.first else { return L("None") }
        return terms.count == 1 ? first.label : L("\(terms.count) terms")
    }

    /// The conditions that a recording of an item in this state must still meet, each with its position here. A
    /// condition that keeps no term passes no recording.
    func remaining(for state: Search.ItemState) -> [(position: Int, condition: Search.Condition)] {
        enumerated().compactMap { position, condition in
            guard !condition.terms.contains(where: { $0.holds(for: state) }) else { return nil }
            let terms = condition.terms.filter { !$0.asksItem }
            return (position: position, condition: Search.Condition(terms: terms))
        }
    }
}

/// Tests the items of a page against its conditions. An item passes when its own state meets the switch terms and one
/// of its recordings meets the other terms.
struct ItemFilter {
    private struct Rest {
        var conditions: [Search.Condition]
        var recordings: Set<String>
    }

    private let filters: SearchFilters
    private let asksItem: Bool
    /// Each state is worked out once, because a page tests thousands of items.
    private var rests: [Search.ItemState: Rest] = [:]

    init(_ conditions: [Search.Condition], filters: SearchFilters) {
        self.filters = filters
        asksItem = conditions.askItem
        for state in asksItem ? Search.ItemState.all : [Search.ItemState()] {
            let rest = conditions.remaining(for: state).map(\.condition)
            rests[state] = Rest(
                conditions: rest, recordings: rest.isEmpty ? [] : filters.recordings(matching: rest))
        }
    }

    /// `performer` names an item that stands for a performer: a role term asks what that person did. `state` is read
    /// only for a condition that asks for it.
    func keeps(recordings: [String], performer: String? = nil, state: () -> Search.ItemState) -> Bool {
        guard let rest = rests[asksItem ? state() : Search.ItemState()] else { return false }
        guard !rest.conditions.isEmpty else { return true }
        if let performer { return filters.passes(rest.conditions, person: performer, recordings: recordings) }
        return recordings.contains { rest.recordings.contains($0) }
    }
}
