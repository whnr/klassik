import SwiftUI

/// The Results page on the Library stack: the term as its title, the find row and the sentence of a list page, then
/// Search's sections. The visit lives in this view only, so it writes no recent search and leaves the Search tab as
/// it was.
struct ResultsPageView: View {
    @Environment(AppModel.self) private var model
    @State private var visit: ResultsVisit
    @State private var joining: Int?
    @State private var showsFilters = false
    @State private var live = LiveSearch()
    @FocusState private var focused: Bool

    init(start: ResultsStart) {
        _visit = State(initialValue: ResultsVisit(start: start))
    }

    var body: some View {
        ScrollViewReader { proxy in
            page(proxy)
        }
    }

    private func page(_ proxy: ScrollViewProxy) -> some View {
        let library = model.library
        let typed = !visit.findText.trimmingCharacters(in: .whitespaces).isEmpty
        let found = typed ? live.results : nil
        let order = model.recordingOrder
        let page = ResultsPage(
            visit: visit, found: found, filters: library.searchFilters, index: library.index,
            listener: { SearchResults.listener(for: $0, model: model) }, isFavourite: { order.isFavourite($0) })
        // While a search runs, the page keeps the last results, as Search does.
        let settled = !typed || live.isShowing(visit.findText)
        return PageList {
            HStack(spacing: Layout.searchRowGap) {
                SearchField(
                    text: $visit.findText, focused: $focused, prompt: "Find in results", identifier: "list-find")
                FiltersButton(conditions: showsFilters ? 0 : visit.conditions.count, isOpen: showsFilters) {
                    focused = false
                    showsFilters.toggle()
                }
            }
            .pageEdges(top: Layout.listFindTop, bottom: Layout.listFindBottom)
            .listRowSeparator(.hidden)
            if settled || page.count > 0 {
                SearchResults(
                    results: page.filtered.results, matching: page.filtered.matching, proxy: proxy, lines: page.lines,
                    filtered: .init(
                        sentence: page.sentence, canReset: !visit.conditions.isEmpty,
                        reset: {
                            visit.conditions = []
                            joining = nil
                        }))
            }
        }
        .pageTitle(page.title)
        .environment(\.pageHeadingBottom, 0)
        .scrollDismissesKeyboard(.immediately)
        .sheet(isPresented: $showsFilters) {
            FilterSheet(
                conditions: $visit.conditions, joining: $joining, pool: library.searchFilters.pool(of: found),
                results: page.count, done: {})
        }
        .onDisappear { showsFilters = false }
        .task(id: Query(text: visit.findText, version: library.indexVersion)) {
            await live.show(visit.findText, version: library.indexVersion) { await library.results(for: $0) }
        }
    }

    /// A search runs again when the text or the index changes.
    private struct Query: Equatable {
        var text: String
        var version: Int
    }
}
