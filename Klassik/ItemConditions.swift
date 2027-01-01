import Foundation

extension Search {
    /// What the listener did with an item: a result of Search, a line of a list page or a card of a Library row.
    struct ItemState: Hashable, Sendable {
        var isFavourite = false
        var isHeard = false

        static let all = [false, true].flatMap { favourite in
            [false, true].map { ItemState(isFavourite: favourite, isHeard: $0) }
        }
    }

    /// The items with a favourite mark: works by ID, people by name, albums by the ID of the server.
    struct Favourites: Sendable {
        var works: Set<String> = []
        var people: Set<String> = []
        var albums: Set<String> = []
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

extension [Search.Term] {
    /// The switches after the scopes of the filter sheet, the same for Search, a list page and a Library row. A place
    /// leaves out a switch that all of its items meet, or none, because it filters nothing there.
    static func switches(without idle: Set<Search.Term> = []) -> [Search.Term] {
        [.onThisIPhone, .favourites, .neverHeard].filter { !idle.contains($0) }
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

/// Tests the items of Search, a list page or a Library row against the conditions. An item passes when its own state
/// meets the switch terms and one of its recordings meets the other terms.
struct ItemFilter {
    /// What a recording of an item must still meet. Without conditions the state of the item meets them all.
    private struct Rest {
        var conditions: [Search.Condition]
        /// The positions of the recordings that meet them.
        var passing: Set<Int>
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
            rests[state] = Rest(conditions: rest, passing: rest.isEmpty ? [] : filters.positions(matching: rest))
        }
    }

    /// `performer` names an item that stands for a performer: a role term asks what that person did. `state` is read
    /// only for a condition that asks for it.
    func keeps(recordings: [String], performer: String? = nil, state: () -> Search.ItemState) -> Bool {
        guard let rest = remainder(for: state) else { return true }
        return recordings.contains { id in
            filters.position(of: id).map { passes($0, rest, performer: performer) } ?? false
        }
    }

    /// The recordings of an item that pass, by position, for a result that counts them. Nil when the state of the item
    /// meets every condition: then all of its recordings count.
    func passing(_ positions: [Int], performer: String? = nil, state: () -> Search.ItemState) -> Set<Int>? {
        remainder(for: state).map { rest in Set(positions.filter { passes($0, rest, performer: performer) }) }
    }

    /// Nil when the state meets every condition.
    private func remainder(for state: () -> Search.ItemState) -> Rest? {
        rests[asksItem ? state() : Search.ItemState()].flatMap { $0.conditions.isEmpty ? nil : $0 }
    }

    private func passes(_ position: Int, _ rest: Rest, performer: String?) -> Bool {
        guard rest.passing.contains(position) else { return false }
        guard let performer else { return true }
        return filters.passes(rest.conditions, person: performer, at: position)
    }
}
