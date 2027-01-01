import SwiftUI

/// The Results page on the Library stack: the term as its title, the find row and the sentence of a list page, then
/// Search's sections. The visit lives in this view only, so it writes no recent search and leaves the Search tab as
/// it was.
struct ResultsPageView: View {
    @Environment(AppModel.self) private var model
    @State private var visit: ResultsVisit
    @State private var joining: Int?
    @State private var live = LiveSearch()
    @FocusState private var focused: Bool

    init(start: ResultsStart) {
        _visit = State(initialValue: ResultsVisit(start: start))
    }

    var body: some View {
        let library = model.library
        let typed = !visit.findText.trimmingCharacters(in: .whitespaces).isEmpty
        let found = typed ? live.results : nil
        let order = model.recordingOrder
        let favourites = order.favouriteMarks
        let page = ResultsPage(
            visit: visit, found: found, filters: library.searchFilters, index: library.index, favourites: favourites,
            listener: { SearchResults.listener(for: $0, model: model) }, isFavourite: { order.isFavourite($0) })
        // While a search runs, the page keeps the last results, as Search does.
        let settled = !typed || live.isShowing(visit.findText)
        FindPage(
            title: page.title, prompt: "Find in results", findText: $visit.findText, focused: $focused,
            conditions: visit.conditions.count
        ) { proxy in
            if settled || page.count > 0 {
                SearchResults(
                    results: page.filtered.results, matching: page.filtered.matching, proxy: proxy, lines: page.lines,
                    filtered: .init(sentence: page.sentence, reset: visit.conditions.isEmpty ? nil : { reset() }))
            }
        } filters: {
            FilterSheet(
                conditions: $visit.conditions, joining: $joining,
                pool: library.searchFilters.pool(of: found, conditions: visit.conditions, favourites: favourites),
                results: page.count, done: {})
        }
        .task(id: Query(text: visit.findText, version: library.indexVersion)) {
            await live.show(visit.findText, version: library.indexVersion) { await library.results(for: $0) }
        }
    }

    private func reset() {
        visit.conditions = []
        joining = nil
    }

    /// A search runs again when the text or the index changes.
    private struct Query: Equatable {
        var text: String
        var version: Int
    }
}
