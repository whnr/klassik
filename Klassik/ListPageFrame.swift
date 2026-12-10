import SwiftUI

/// The title, find row, sentence and results share one scroll, as list.html draws them.
struct ListPageFrame: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    let page: ListPage
    @Binding var visit: ListPageVisit
    @State private var showsFilters = false
    @State private var folded: Set<ListPage.Section.ID> = []
    @FocusState private var focused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            list(proxy)
        }
    }

    private func list(_ proxy: ScrollViewProxy) -> some View {
        PageList {
            HStack(spacing: Layout.searchRowGap) {
                SearchField(
                    text: $visit.findText, focused: $focused,
                    prompt: [.albums, .recordings].contains(page.kind) ? "Find by title" : "Find by name",
                    identifier: "list-find")
                FiltersButton(conditions: showsFilters ? 0 : visit.conditions.count, isOpen: showsFilters) {
                    focused = false
                    showsFilters.toggle()
                }
            }
            .pageEdges(top: Layout.listFindTop, bottom: Layout.listFindBottom)
            .listRowSeparator(.hidden)
            Text(summary)
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .environment(
                    \.openURL,
                    OpenURLAction { url in
                        if let key = SectionSentence.key(of: url), let id = ListPage.Section.ID(rawValue: key) {
                            open(id, proxy)
                        } else {
                            visit.showAll()
                        }
                        return .handled
                    }
                )
                .pageEdges(bottom: page.count == 0 ? 0 : Layout.listFirstGap)
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("list-summary")
            ForEach(page.sections) { section in
                if let title = section.title {
                    CountedHeading(
                        title, count: section.lines.count,
                        fold: (
                            folded.contains(section.id),
                            {
                                if folded.contains(section.id) {
                                    folded.remove(section.id)
                                } else {
                                    folded.insert(section.id)
                                }
                            }
                        )
                    )
                    .id(section.id)
                }
                if !folded.contains(section.id) {
                    PageLines(lines: section.lines, form: visit.form)
                }
            }
            if let empty = page.empty {
                VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                    Text(emptyTitle(empty))
                        .typeStyle(.headline)
                    Text(emptyMessage(empty))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
                .pageEdges(top: Layout.listEmptyPadding, bottom: Layout.listEmptyPadding)
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("list-empty")
            }
        }
        .pageTitle(page.title)
        .environment(\.pageHeadingBottom, 0)
        .scrollDismissesKeyboard(.immediately)
        .sheet(isPresented: $showsFilters) {
            ListPageFilters(page: page, visit: $visit, pool: pool)
        }
        .onDisappear { showsFilters = false }
    }

    private var summary: AttributedString {
        ListPageSummary.text(
            page.sentence, counts: page.sectionCounts, canReset: !visit.conditions.isEmpty,
            style: LinkStyle(contrast: contrast))
    }

    /// A tap on a count unfolds its section and scrolls its heading to the top.
    private func open(_ id: ListPage.Section.ID, _ proxy: ScrollViewProxy) {
        folded.remove(id)
        Task {
            await Task.yield()
            proxy.scrollTo(id, anchor: .top)
        }
    }

    private func emptyTitle(_ empty: ListPage.Empty) -> LocalizedStringKey {
        switch (empty, page.kind) {
        case (.matches, _): "No matches"
        case (.library, .performers): "No performers yet"
        case (.library, .albums): "No albums yet"
        case (.library, .recordings): "No recordings yet"
        case (.library, _): "No composers yet"
        }
    }

    private func emptyMessage(_ empty: ListPage.Empty) -> LocalizedStringKey {
        switch (empty, page.kind) {
        case (.matches, .albums), (.matches, .recordings): "Change the title or filters."
        case (.matches, _): "Change the name or filters."
        case (.library, .performers): "Performers in your library appear here."
        case (.library, .albums): "Albums in your library appear here."
        case (.library, .recordings): "Recordings in your library appear here."
        case (.library, _): "Composers in your library appear here."
        }
    }

    /// Picker counts follow find text but leave the current conditions for the picker to apply. Each item is one
    /// row, as the page counts them.
    private var pool: Search.Pool {
        let tokens = Search.words(of: visit.findText)
        let items = ListPage.items(of: page.kind, in: model.library.index)
            .filter { Search.matches(tokens, Search.words(of: $0.name)) }
        return model.library.searchFilters.pool(rows: items.map(\.recordings))
    }
}

/// The sentence under the find row. With conditions it ends with the link "reset filters".
enum ListPageSummary {
    static let reset = URL(string: "klassik-list:reset")

    static func text(
        _ sentence: String, counts: [SectionCount] = [], canReset: Bool, style: LinkStyle
    ) -> AttributedString {
        var text = SectionSentence.linked(sentence, counts: counts, style: style)
        if canReset {
            text += AttributedString("; ") + style.link(AttributedString(L("reset filters")), to: reset)
        }
        text += AttributedString(".")
        return text
    }
}

private struct ListPageFilters: View {
    private enum Level: String { case settings, filter, sort, form }
    @Environment(\.dismiss) private var dismiss
    let page: ListPage
    @Binding var visit: ListPageVisit
    let pool: Search.Pool
    @State private var level = Level.settings
    @State private var joining: Int?

    var body: some View {
        if level == .filter {
            FilterSheet(
                conditions: $visit.conditions, joining: $joining, pool: pool, results: page.count,
                done: {}, title: "Filter", back: { level = .settings }, noun: page.noun)
        } else {
            SheetFrame(
                title: title, count: page.resultsCount,
                back: level == .settings ? nil : { level = .settings }, done: { dismiss() }, identifier: "list-filter"
            ) {
                EditCard {
                    switch level {
                    case .settings:
                        setting("Filter", value: filterLabel, level: .filter)
                        LineSeparator()
                        setting("Sort", value: visit.sort.title, level: .sort)
                        if page.forms.count > 1 {
                            LineSeparator()
                            setting("Form", value: visit.form.title, level: .form)
                        }
                    case .sort:
                        ForEach(Array(page.sorts.enumerated()), id: \.offset) { position, sort in
                            choice(sort.title, selected: visit.sort == sort) {
                                visit.sort = sort
                                level = .settings
                            }
                            .overlay(alignment: .top) { if position > 0 { LineSeparator() } }
                        }
                    case .form:
                        ForEach(Array(page.forms.enumerated()), id: \.offset) { position, form in
                            choice(form.title, selected: visit.form == form) {
                                visit.form = form
                                level = .settings
                            }
                            .overlay(alignment: .top) { if position > 0 { LineSeparator() } }
                        }
                    case .filter: EmptyView()
                    }
                }
            }
            .sheetFrame()
        }
    }

    private var title: LocalizedStringKey {
        switch level {
        case .settings: "Filters"
        case .filter: "Filter"
        case .sort: "Sort"
        case .form: "Form"
        }
    }

    private var filterLabel: String {
        let terms = visit.conditions.flatMap(\.terms)
        guard let first = terms.first else { return L("None") }
        return terms.count == 1 ? first.name : L("\(terms.count) terms")
    }

    private func setting(_ key: String, value: String, level: Level) -> some View {
        Button {
            self.level = level
        } label: {
            DisclosureRow {
                HStack(spacing: Layout.editLineGap) {
                    Text(LocalizedStringKey(key)).foregroundStyle(Palette.textPrimary)
                    Spacer(minLength: 0)
                    Text(verbatim: value).foregroundStyle(Palette.textSecondary)
                        .multilineTextAlignment(.trailing)
                }
            }
            .typeStyle(.body)
            .padding(.horizontal, Layout.editLineInset)
            .frame(minHeight: Layout.editLineHeight)
            .contentShape(.rect)
        }
        .buttonStyle(FlatPress())
        .accessibilityIdentifier("list-setting-\(level.rawValue)")
    }

    private func choice(_ name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Layout.editLineGap) {
                Image(systemName: "checkmark")
                    .foregroundStyle(Palette.tint)
                    .frame(width: Layout.editCheckWidth)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
                Text(verbatim: name).foregroundStyle(Palette.textPrimary)
                Spacer(minLength: 0)
            }
            .typeStyle(.body)
            .padding(.horizontal, Layout.editLineInset)
            .frame(minHeight: Layout.editLineHeight)
            .contentShape(.rect)
        }
        .buttonStyle(FlatPress())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
