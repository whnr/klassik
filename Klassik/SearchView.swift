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

/// A round button beside the field, as search.html .fieldrow .roundglass draws it.
private struct RoundButton: View {
    let symbol: String
    let icon: CGFloat
    let label: String
    let identifier: String
    var isEnabled = true
    var isOn = false
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var size = Layout.searchButton

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .frame(width: icon * size / Layout.searchButton, height: icon * size / Layout.searchButton)
                .foregroundStyle(isEnabled ? (isOn ? Palette.tint : Palette.textPrimary) : Palette.textTertiary)
                .frame(width: size, height: size)
                .background(Palette.fillQuiet, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(FlatPress())
        // The x pill stays in place when there is nothing to clear, so the field never changes width.
        .disabled(!isEnabled)
        .accessibilityLabel(LocalizedStringKey(label))
        .accessibilityIdentifier(identifier)
    }
}

/// Filters, with a badge that counts the conditions while the sheet is closed.
struct FiltersButton: View {
    let conditions: Int
    let isOpen: Bool
    let action: () -> Void
    @ScaledMetric(relativeTo: .caption) private var badge = Layout.badgeSize

    var body: some View {
        RoundButton(
            symbol: "line.3.horizontal.decrease", icon: Layout.searchButtonIcon, label: "Filters",
            identifier: "search-filters", isOn: isOpen, action: action
        )
        .overlay(alignment: .topTrailing) {
            if conditions > 0 {
                Text(conditions.localized())
                    .typeStyle(.caption1)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, Layout.badgePadding)
                    .frame(minWidth: badge, minHeight: badge)
                    .background(Palette.accentFill, in: Capsule())
                    .offset(x: -Layout.badgeOffset, y: Layout.badgeOffset)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityValue(conditions > 0 ? WorkIndex.Recording.count(conditions, .condition) : "")
    }
}

/// The search field row: a magnifier, the text and a clear button that clears the text only.
/// Search pages need a field under the title. The Search tab moves `searchable` to the bottom.
struct SearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var submit: () -> Void = {}
    var prompt: LocalizedStringKey = "Work or name"
    var identifier = "search-field"
    @ScaledMetric(relativeTo: .body) private var height = Layout.searchFieldHeight
    @ScaledMetric(relativeTo: .body) private var icon = Layout.searchFieldIcon

    var body: some View {
        HStack(spacing: Layout.searchFieldGap) {
            Image(systemName: "magnifyingglass")
                .resizable()
                .scaledToFit()
                .frame(width: icon, height: icon)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Palette.textSecondary))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .focused(focused)
                .submitLabel(.search)
                .onSubmit {
                    focused.wrappedValue = false
                    submit()
                }
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier(identifier)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Palette.textSecondary)
                }
                .buttonStyle(FlatPress())
                .accessibilityLabel("Clear")
                .accessibilityIdentifier("search-clear")
            }
        }
        .padding(.leading, Layout.searchFieldLeading)
        .padding(.trailing, Layout.searchFieldTrailing)
        .frame(minHeight: height)
        .background(Palette.fillQuiet, in: RoundedRectangle(cornerRadius: Layout.searchFieldCorner))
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

/// Composers, works, albums, then performers, each in its own section. A recording shows only inside its
/// work, so Albums holds only albums. Each result is the Rich list line of its list page.
struct SearchResults: View {
    /// The sentence of the Results page names its conditions and ends with "reset filters".
    struct Filtered {
        /// The sentence of `ResultsPage`, without the reset link.
        var sentence: String
        var canReset: Bool
        var reset: () -> Void
    }

    @Environment(AppModel.self) private var model
    let results: Search.Results
    /// The recordings of each work that pass the conditions. Empty without conditions.
    let matching: [String: Int]
    let proxy: ScrollViewProxy
    /// Lines that the page built already. Nil builds them here.
    var lines: Search.Lines?
    /// Set on the Results page. Search names no conditions in its sentence.
    var filtered: Filtered?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var folds = SectionFolds()

    /// A section keeps its heading when folded and drops its rows. Reduce Motion gets the short cross-fade.
    private func heading(_ title: String, count: Int) -> CountedHeading {
        CountedHeading(
            title, count: count,
            fold: (
                folds.isFolded(title),
                {
                    withAnimation(Motion.open.animation(reduceMotion: reduceMotion)) { folds.toggle(title) }
                }
            ))
    }

    /// The listener facts of the people that the results show, each as their list page reads them.
    @MainActor static func listener(for results: Search.Results, model: AppModel) -> ListPage.Listener {
        let order = model.recordingOrder
        func person(_ name: String, facts: PersonFacts?) -> (String, ListPage.Listener.Person) {
            (name, .init(years: facts?.years, isFavourite: order.isFavourite(person: name)))
        }
        let people =
            results.composers.map { person($0.name, facts: model.people.facts(of: .composer($0.name))) }
            + results.performers.map { person($0.name, facts: model.people.facts(of: .performer($0.name))) }
        return ListPage.Listener(
            people: Dictionary(people, uniquingKeysWith: { first, _ in first }),
            albums: Set(results.albums.map(\.id).filter { order.isFavourite(album: $0) }))
    }

    var body: some View {
        let order = model.recordingOrder
        let lines =
            self.lines
            ?? Search.Filtered(results: results, matching: matching).lines(
                in: model.library.index, listener: Self.listener(for: results, model: model),
                isFavourite: { order.isFavourite($0) })
        let works = Dictionary(results.works.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let albums = Dictionary(results.albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        sentence(lines)
        if filtered != nil && lines.total == 0 {
            Text("No work, name or album matches.")
                .typeStyle(.subheadline)
                .foregroundStyle(Palette.textSecondary)
                .listRowSeparator(.hidden)
                .pageEdges(top: Layout.searchNoMatchTop)
                .accessibilityIdentifier("search-no-match")
        }
        section("Composers", lines.composers) { _ in SearchRow() }
        section("Works", lines.works) { SearchRow(work: $0.destination.work.flatMap { works[$0] }) }
        section("Albums", lines.albums) { SearchRow(album: $0.destination.album.flatMap { albums[$0] }) }
        section("Performers", lines.performers) { _ in SearchRow() }
    }

    /// "13 results: 9 Works, 4 Albums." opens the results, under the pinned find row; a section of one reads singular.
    /// The Results page adds its conditions and "reset filters", as a list page does.
    private func sentence(_ lines: Search.Lines) -> some View {
        let style = LinkStyle(contrast: contrast)
        let counts = lines.sectionCounts
        let text: AttributedString
        if let filtered {
            text = ListPageSummary.text(
                filtered.sentence, counts: counts.count > 1 ? counts : [], canReset: filtered.canReset, style: style)
        } else {
            text = SectionSentence.linked(lines.sentence + ".", counts: counts, style: style)
        }
        return Text(text)
            .typeStyle(.body)
            .foregroundStyle(Palette.textPrimary)
            .environment(
                \.openURL,
                OpenURLAction { url in
                    if let key = SectionSentence.key(of: url) {
                        open(key, in: lines)
                    } else {
                        filtered?.reset()
                    }
                    return .handled
                }
            )
            .pageEdges(bottom: lines.total == 0 ? 0 : Layout.listFirstGap)
            .listRowSeparator(.hidden)
            .accessibilityIdentifier(filtered == nil ? "search-summary" : "list-summary")
    }

    /// A tap on a count unfolds its section and brings its heading to the top.
    private func open(_ key: String, in lines: Search.Lines) {
        if folds.isFolded(key) {
            withAnimation(Motion.open.animation(reduceMotion: reduceMotion)) { folds.toggle(key) }
        }
        let rows = lines.rows(above: key, folds: folds)
        Task {
            await Task.yield()
            Motion.scroll(passing: rows, reduceMotion: reduceMotion) { proxy.scrollTo(key, anchor: .top) }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ lines: [PageLine], row: @escaping (PageLine) -> SearchRow) -> some View {
        if !lines.isEmpty {
            Section {
                heading(title, count: lines.count).id(title)
                if !folds.isFolded(title) {
                    PageLines(lines: lines, form: .rich, identifier: Self.identifier, row: row)
                }
            }
        }
    }

    /// The walk finds every person of Search by one name, whatever the section.
    private static func identifier(_ line: PageLine) -> String {
        switch line.destination {
        case .work: "search-work"
        case .album: "search-album"
        default: "search-person"
        }
    }
}

/// A work row and an album row keep the playing mark, the swipes and the long-press menu of their list rows.
private struct SearchRow: ViewModifier {
    @Environment(AppModel.self) private var model
    var work: WorkIndex.Work?
    var album: WorkIndex.Album?

    @ViewBuilder func body(content: Content) -> some View {
        let playing = model.playback.item
        if let work {
            content
                .playingRow(playing?.work.id == work.id)
                .workActions(work, order: model.recordingOrder)
        } else if let album {
            content
                .playingRow(playing?.recording.albumKey.map { album.keys.contains($0) } ?? false)
                .itemActions(.album(album))
        } else {
            content
        }
    }
}

extension PageLine.Destination {
    fileprivate var work: String? {
        switch self {
        case .work(let id): id
        default: nil
        }
    }

    fileprivate var album: String? {
        switch self {
        case .album(let id): id
        default: nil
        }
    }
}
