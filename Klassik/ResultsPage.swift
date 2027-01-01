import Foundation

/// What a genre line hands to the Results page: its term, and the conditions of the page that it was opened from.
struct ResultsStart: Hashable, Sendable {
    var term: Search.Term
    var conditions: [Search.Condition] = []
}

/// The visit of a Results page. It has no store, so the page saves nothing: no recent search and no state of the
/// Search tab.
struct ResultsVisit {
    /// The term names the page, also when the conditions change or lose the term.
    let title: String
    var conditions: [Search.Condition]
    var findText = ""

    init(start: ResultsStart) {
        title = start.term.name
        conditions = [Search.Condition(terms: [start.term])] + start.conditions
    }
}

/// The Results page, as search.html draws it with a term: Search for one term on the Library stack, with the list
/// page head. Its results are those of Search for the same text and conditions, in Search's sections and order.
struct ResultsPage {
    var title: String
    var filtered: Search.Filtered
    var lines: Search.Lines
    /// "6 results: 1 Composer, 2 Works, 2 Albums, 1 Performer; filtered by Genre is Piano", without the reset link.
    var sentence: String

    /// The rows of the page, as the sentence and the filter sheet count them.
    var count: Int { lines.total }

    /// `found` holds the results of the find text; nil stands for no text. The listener gives the facts of the
    /// people that the results show, as on Search.
    init(
        visit: ResultsVisit, found: Search.Results?, filters: SearchFilters, index: WorkIndex,
        favourites: Search.Favourites = .init(), listener: (Search.Results) -> ListPage.Listener = { _ in .init() },
        isFavourite: (WorkIndex.Work) -> Bool = { _ in false }
    ) {
        title = visit.title
        // With no condition left and no text, the page lists every row, as search.html does on a Results page.
        filtered =
            visit.conditions.isEmpty
            ? Search.Filtered(results: found ?? filters.everyResult)
            : filters.narrow(found, by: visit.conditions, favourites: favourites)
        lines = filtered.lines(in: index, listener: listener(filtered.results), isFavourite: isFavourite)
        sentence =
            visit.conditions.isEmpty
            ? lines.sentence : L("\(lines.sentence); filtered by \(ListPage.conditionsText(visit.conditions))")
    }
}
