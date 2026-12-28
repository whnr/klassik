import SwiftUI

/// The Search place: one field at the top under the back arrow, no large title, and the
/// results in sections under it. Only the results scroll. Filters beside the field opens the conditions in a sheet;
/// the results stay live above it.
/// The field is drawn here, not by `searchable`: the system would move that field to the bottom of the screen,
/// onto the keyboard.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @State private var text = ""
    @State private var conditions: [Search.Condition] = []
    /// The condition that the next term of the sheet joins with "or".
    @State private var joining: Int?
    @State private var showsFilters = false
    @FocusState private var focused: Bool
    /// The start that the page last handled.
    @State private var started: Int?
    @State private var live = LiveSearch()

    private var recent: RecentSearches { model.recentSearches }

    /// Keeps what the session searched as its recent search.
    private func commit() {
        recent.commit(text: text, conditions: RecentSearch.terms(of: conditions))
    }

    var body: some View {
        ScrollViewReader { proxy in
            page(proxy)
        }
    }

    @ViewBuilder
    private func page(_ proxy: ScrollViewProxy) -> some View {
        let typed = !text.trimmingCharacters(in: .whitespaces).isEmpty
        let found = typed ? live.results : nil
        let filtered =
            conditions.isEmpty
            ? Search.Filtered(results: found ?? Search.Results())
            : model.library.searchFilters.narrow(found, by: conditions)
        // While a search runs, the page keeps the last results; an empty result is no match only when it is current.
        let settled = !typed || live.isShowing(text)
        PageList {
            OfflineLine()
            // A search of conditions only shows results; the recent list belongs to an empty search.
            if !typed && conditions.isEmpty {
                // Klassik shows no suggestions: it knows no content that the listener does not.
                if !recent.entries.isEmpty {
                    RecentList(recent: recent) { entry in
                        text = entry.text
                        conditions = entry.searchConditions
                        joining = nil
                        focused = false
                        recent.restore(entry)
                    }
                }
                Section {
                    if recent.entries.isEmpty {
                        Text("Type a work, a catalogue number such as Op. 67 or K. 626, or a name.")
                            .typeStyle(.subheadline)
                            .foregroundStyle(Palette.textSecondary)
                            .listRowSeparator(.hidden)
                            .pageEdges(top: Layout.searchHintTop, bottom: Layout.rowPadding)
                            .accessibilityIdentifier("search-hint")
                    }
                }
            } else if filtered.results.isEmpty && settled {
                Text("No work, name or album matches.")
                    .typeStyle(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
                    .listRowSeparator(.hidden)
                    .pageEdges(top: Layout.searchNoMatchTop)
                    .accessibilityIdentifier("search-no-match")
            } else if !filtered.results.isEmpty {
                SearchResults(results: filtered.results, matching: filtered.matching, proxy: proxy)
            }
        }
        .navigationTitle(Place.search.title)
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.pageHeading, "")
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: Layout.searchRowGap) {
                SearchField(text: $text, focused: $focused, submit: commit)
                FiltersButton(conditions: showsFilters ? 0 : conditions.count, isOpen: showsFilters) {
                    // The keyboard goes down as the sheet rises; the sheet never rides on the search keyboard.
                    focused = false
                    showsFilters.toggle()
                }
                // The tip speaks of an empty search. Text or a condition takes it away.
                .barTip(
                    .searchFilters, edge: .bottom, when: text.isEmpty && conditions.isEmpty && !showsFilters)
                RoundButton(
                    symbol: "xmark", icon: Layout.searchResetIcon, label: "Clear search and filters",
                    identifier: "search-reset", isEnabled: !text.isEmpty || !conditions.isEmpty
                ) {
                    // The x pill ends the session: the next search is a new entry.
                    commit()
                    recent.endSession()
                    text = ""
                    conditions = []
                    joining = nil
                }
            }
            .pagePadding()
            .padding(.bottom, Layout.searchRowBottom)
            .background(Palette.backgroundPage)
        }
        .scrollDismissesKeyboard(.immediately)
        .sheet(isPresented: $showsFilters) {
            FilterSheet(
                conditions: $conditions, joining: $joining, pool: pool(of: found),
                results: typed || !conditions.isEmpty ? filtered.results.rowCount : nil, done: commit)
        }
        .onAppear(perform: start)
        .onChange(of: navigator.searchStarts, start)
        // Opening a result and leaving the page commit the search of the session.
        .onChange(of: navigator.pages(in: .search).count) { before, after in
            showsFilters = false
            if after > before { commit() }
        }
        .onChange(of: navigator.selection) { before, _ in
            if before == .search {
                commit()
                showsFilters = false
            }
        }
        .onDisappear { showsFilters = false }
        .task(id: Query(text: text, version: model.library.indexVersion)) {
            let library = model.library
            await live.show(text, version: library.indexVersion) { await library.results(for: $0) }
        }
    }

    /// A search runs again when the text or the index changes.
    private struct Query: Equatable {
        var text: String
        var version: Int
    }

    /// The result rows that the text found. The sheet counts only these.
    private func pool(of found: Search.Results?) -> Search.Pool {
        model.library.searchFilters.pool(of: found)
    }

    /// A tab or a link opens Search empty, with the keyboard up, as the system Search tab does. The root appears
    /// again after Back from a result; that arrival is no new start, so the search stays.
    private func start() {
        guard navigator.searchStarts != started else { return }
        started = navigator.searchStarts
        commit()
        recent.endSession()
        text = ""
        conditions = []
        joining = nil
        showsFilters = false
        focused = navigator.selection == .search
    }
}

/// The recent searches of the empty page, newest first, each with its text and its conditions, and Clear
///. A tap restores the search.
private struct RecentList: View {
    let recent: RecentSearches
    let restore: (RecentSearch) -> Void
    @ScaledMetric(space: .inGroup) private var gap: CGFloat
    @ScaledMetric(relativeTo: .body) private var icon = Layout.searchRecentIcon

    var body: some View {
        let entries = recent.entries
        Section {
            HStack(alignment: .firstTextBaseline) {
                Text("Recent")
                    .typeStyle(Layout.sectionHeading)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Clear") { recent.clear() }
                    .typeStyle(Layout.sectionHeading)
                    .foregroundStyle(Palette.tint)
                    // A row of a list sends a tap anywhere on it to a bordered button.
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("search-recent-clear")
            }
            .pageSectionHeader(true)
            ForEach(entries) { entry in
                Button {
                    restore(entry)
                } label: {
                    HStack(spacing: Layout.rowGap) {
                        // A search of conditions only shows the filter symbol, as its line names no text.
                        Image(systemName: entry.text.isEmpty ? "line.3.horizontal.decrease" : "magnifyingglass")
                            .resizable()
                            .scaledToFit()
                            .frame(width: icon, height: icon)
                            .foregroundStyle(Palette.textSecondary)
                            .accessibilityHidden(true)
                        lines(entry)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search-recent")
                .itemSeparator(first: entry.id == entries.first?.id, last: entry.id == entries.last?.id)
            }
        }
    }

    private func lines(_ entry: RecentSearch) -> some View {
        VStack(alignment: .leading, spacing: gap) {
            if !entry.text.isEmpty {
                Text(entry.text).typeStyle(.body)
            }
            if !entry.conditions.isEmpty {
                Text(entry.conditionLine)
                    .typeStyle(entry.text.isEmpty ? .body : .subheadline)
                    .foregroundStyle(entry.text.isEmpty ? Palette.textPrimary : Palette.textSecondary)
            }
        }
        .ink()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
