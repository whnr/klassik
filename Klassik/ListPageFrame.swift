import SwiftUI

/// The title, find row, sentence and results share one scroll, as list.html draws them.
struct ListPageFrame: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                    prompt: "Find",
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
                        title, count: section.headingCount,
                        fold: (
                            folded.contains(section.id),
                            {
                                withAnimation(Motion.open.animation(reduceMotion: reduceMotion)) {
                                    if folded.contains(section.id) {
                                        folded.remove(section.id)
                                    } else {
                                        folded.insert(section.id)
                                    }
                                }
                            }
                        ),
                        // The summary already supplies the first section's gap, as list.css draws it.
                        top: page.kind == .favourites && section.id == page.sections.first?.id ? 0 : Layout.sectionTop
                    )
                    .id(section.id)
                }
                if !folded.contains(section.id) {
                    lines(section)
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

    /// Favourites names its own lines, so the walk tells a favourite composer from one that only carries favourites.
    @ViewBuilder private func lines(_ section: ListPage.Section) -> some View {
        let form = section.form ?? visit.form
        if page.kind == .favourites {
            let order = model.recordingOrder
            let index = model.library.index
            PageLines(
                lines: section.lines, form: form, identifier: FavouriteLine.identifier,
                menu: { FavouriteLine.menu($0, index: index, order: order) }, row: { FavouriteLine(line: $0) })
        } else if page.kind == .genres {
            // values.html: a genre opens the Results page on this stack and carries the page's conditions.
            PageLines(lines: section.lines, form: .compact, openValue: openResults)
        } else {
            PageLines(lines: section.lines, form: form)
        }
    }

    private func openResults(_ destination: PageLine.Destination) {
        guard case .genre(let name) = destination else { return }
        focused = false
        let start = ResultsStart(term: .init(scope: .genres, name: name), conditions: visit.conditions)
        navigator.open(.results(start), in: navigator.selection)
    }

    private var summary: AttributedString {
        ListPageSummary.text(
            page.sentence, counts: page.sectionCounts, canReset: !visit.conditions.isEmpty,
            style: LinkStyle(contrast: contrast))
    }

    /// A tap on a count unfolds its section and brings its heading to the top.
    private func open(_ id: ListPage.Section.ID, _ proxy: ScrollViewProxy) {
        withAnimation(Motion.open.animation(reduceMotion: reduceMotion)) { _ = folded.remove(id) }
        let rows = page.rows(above: id, folded: folded)
        Task {
            await Task.yield()
            Motion.scroll(passing: rows, reduceMotion: reduceMotion) { proxy.scrollTo(id, anchor: .top) }
        }
    }

    private func emptyTitle(_ empty: ListPage.Empty) -> LocalizedStringKey {
        switch (empty, page.kind) {
        case (.matches, _): "No matches"
        case (.library, .performers): "No performers yet"
        case (.library, .albums): "No albums yet"
        case (.library, .recordings): "No recordings yet"
        case (.library, .roles): "No roles yet"
        case (.library, .genres): "No genres yet"
        case (.library, _): "No composers yet"
        }
    }

    private func emptyMessage(_ empty: ListPage.Empty) -> LocalizedStringKey {
        switch (empty, page.kind) {
        case (.matches, _): "Change the find text or filters."
        case (.library, .performers): "Performers in your library appear here."
        case (.library, .albums): "Albums in your library appear here."
        case (.library, .recordings): "Recordings in your library appear here."
        case (.library, .roles): "Roles in your library appear here."
        case (.library, .genres): "Genres in your library appear here."
        case (.library, _): "Composers in your library appear here."
        }
    }

    /// Picker counts follow find text but leave the current conditions for the picker to apply. Each item is one
    /// row, as the page counts them.
    private var pool: Search.Pool {
        model.library.searchFilters.pool(
            rows: page.findRows, people: page.findPeople, states: page.findStates)
    }
}

/// The actions of a Favourites line. A work and its recordings share one list row, so each takes its own menu and
/// the work keeps the swipes.
private struct FavouriteLine: ViewModifier {
    @Environment(AppModel.self) private var model
    let line: PageLine

    static func identifier(_ line: PageLine) -> String {
        switch line.destination {
        case .composer: line.isFavourite ? "favourite-composer-row" : "composer"
        case .performer: "favourite-performer-row"
        case .album: "favourite-album-row"
        case .recording: "favourite"
        default: line.destination.identifier
        }
    }

    @MainActor static func menu(_ line: PageLine, index: WorkIndex, order: RecordingOrder) -> LinkMenu? {
        switch line.destination {
        case .work(let id):
            return ItemMenu.work(index.work(id), order: order).map(LinkMenu.item)
        case .recording(let workID, let recordingID):
            guard let work = index.work(workID), let recording = work.recordings.first(where: { $0.id == recordingID })
            else { return nil }
            return .item(.recording(recording, of: work, order: order))
        default:
            return nil
        }
    }

    @ViewBuilder func body(content: Content) -> some View {
        let index = model.library.index
        switch line.destination {
        case .album(let id):
            content.itemActions(index.albums.first { $0.id == id }.map(ItemMenu.album))
        case .work(let id):
            content.itemActions(ItemMenu.work(index.work(id), order: model.recordingOrder), contextMenu: false)
        default:
            content
        }
    }
}

/// The sentence under the find row. With conditions it ends with the link "reset filters".
enum ListPageSummary {
    static let reset = URL(string: "klassik-list:reset")

    static func text(
        _ sentence: String, counts: [SectionCount] = [], canReset: Bool, style: LinkStyle
    ) -> AttributedString {
        var text = SectionSentence.link(sentence, counts: counts, style: style)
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
    @State private var level: Level
    @State private var joining: Int?

    init(page: ListPage, visit: Binding<ListPageVisit>, pool: Search.Pool) {
        self.page = page
        _visit = visit
        self.pool = pool
        _level = State(initialValue: Self.hasSettings(page) ? .settings : .filter)
    }

    /// values.html: a page with no Sort and no Form choice opens the Filter level at once, under the title Filters.
    private static func hasSettings(_ page: ListPage) -> Bool { page.sorts.count > 1 || page.forms.count > 1 }

    var body: some View {
        if level == .filter {
            let settings = Self.hasSettings(page)
            FilterSheet(
                conditions: $visit.conditions, joining: $joining, pool: pool, results: page.count,
                done: {}, title: settings ? "Filter" : "Filters", back: settings ? { level = .settings } : nil,
                noun: page.noun, switches: page.kind.filterSwitches)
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
        return terms.count == 1 ? first.label : L("\(terms.count) terms")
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
