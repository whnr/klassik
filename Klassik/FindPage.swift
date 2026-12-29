import SwiftUI

/// The page of a list or of results, as list.html and the Results page of search.html draw it. The title, the find
/// row and the results share one scroll, and Filters opens a sheet over them.
struct FindPage<Results: View, Filters: View>: View {
    let title: String
    let prompt: LocalizedStringKey
    @Binding var findText: String
    /// The page owns the focus, because a tap on a result can end the find.
    var focused: FocusState<Bool>.Binding
    /// The number of conditions that narrow the page.
    let conditions: Int
    @ViewBuilder let results: (ScrollViewProxy) -> Results
    @ViewBuilder let filters: () -> Filters
    @State private var showsFilters = false

    var body: some View {
        ScrollViewReader { proxy in
            PageList {
                HStack(spacing: Layout.searchRowGap) {
                    SearchField(text: $findText, focused: focused, prompt: prompt, identifier: "list-find")
                    FiltersButton(conditions: conditions, isOpen: $showsFilters, focused: focused)
                }
                .pageEdges(top: Layout.listFindTop, bottom: Layout.listFindBottom)
                .listRowSeparator(.hidden)
                results(proxy)
            }
            .pageTitle(title)
            .environment(\.pageHeadingBottom, 0)
            .scrollDismissesKeyboard(.immediately)
            .sheet(isPresented: $showsFilters, content: filters)
            .onDisappear { showsFilters = false }
        }
    }
}
