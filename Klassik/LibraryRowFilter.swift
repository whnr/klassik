import Foundation

extension LibraryRowSetup {
    var searchConditions: [Search.Condition] {
        conditions.map { Search.Condition(terms: $0.map(\.searchTerm)) }
    }

    /// A switch that every item of the row meets, or none, filters nothing, so the row does not offer it.
    var filterSwitches: [Search.Term] {
        var switches = [Search.Term.onThisIPhone]
        if kind != .favourites { switches.append(.favourites) }
        if kind != .heard && sort != .heard { switches.append(.neverHeard) }
        return switches
    }

    /// Tag names stay as tagged. The language supplies the alternatives' joining word.
    var filterSummary: String { filterSummary(in: Localization.shared.language) }

    func filterSummary(in language: AppLanguage) -> String {
        let locale = Localization.shared.locale(for: language)
        return conditions.map { terms in
            terms.map { $0.phrase(in: language) }
                .formatted(.list(type: .or).locale(locale))
        }
        .reduce("") { $0.isEmpty ? $1 : Localization.shared.string("\($0), \($1)", in: language) }
    }
}

extension RecentSearch.Term {
    /// The term inside a title or a subtitle. A tag name stays as tagged.
    func phrase(in language: AppLanguage?) -> String {
        switch kind {
        case .iphone: Localization.shared.string("On this iPhone", in: language)
        case .favourite: Localization.shared.string("favourites", in: language)
        case .unheard: Localization.shared.string("never heard", in: language)
        case .genre, .composer, .conductor, .performer, .role: name
        }
    }
}
