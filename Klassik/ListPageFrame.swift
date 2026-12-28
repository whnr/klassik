import SwiftUI

/// The title, find row, sentence and results share one scroll, as list.html draws them.
struct ListPageFrame: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let page: ListPage
    @Binding var visit: ListPageVisit
    @State private var folds = SectionFolds()
    @FocusState private var focused: Bool

    var body: some View {
        FindPage(
            title: page.title, prompt: "Find", findText: $visit.findText, focused: $focused,
            conditions: visit.conditions.count
        ) { proxy in
            SummaryLine(
                sentence: page.sentence, counts: page.sectionCounts, sections: page.sectionRows,
                isEmpty: page.count == 0, identifier: "list-summary", proxy: proxy, folds: $folds,
                reset: visit.conditions.isEmpty ? nil : { visit.showAll() })
            ForEach(page.sections) { section in
                if let title = section.title {
                    FoldHeading(
                        title: title, section: section.id.rawValue, count: section.headingCount,
                        // The summary already supplies the first section's gap, as list.css draws it.
                        top: page.kind == .favourites && section.id == page.sections.first?.id ? 0 : Layout.sectionTop,
                        folds: $folds)
                }
                if !folds.isFolded(section.id.rawValue) {
                    lines(section)
                }
            }
            if let empty = page.empty {
                let text = empty == .library ? page.traits.empty : nil
                VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                    Text(verbatim: L(text?.title ?? "No matches"))
                        .typeStyle(.headline)
                    Text(verbatim: L(text?.message ?? "Change the find text or filters."))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
                .pageEdges(top: Layout.listEmptyPadding, bottom: Layout.listEmptyPadding)
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("list-empty")
            }
        } filters: {
            ListPageFilters(page: page, visit: $visit, pool: pool)
        }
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
                noun: page.traits.sheetNoun, switches: page.traits.filterSwitches)
        } else {
            SheetFrame(
                title: title, count: page.resultsCount,
                back: level == .settings ? nil : { level = .settings }, done: { dismiss() }, identifier: "list-filter"
            ) {
                EditCard {
                    switch level {
                    case .settings:
                        setting(L("Filter"), value: visit.conditions.settingValue, level: .filter)
                        LineSeparator()
                        setting(L("Sort"), value: visit.sort.title, level: .sort)
                        if page.forms.count > 1 {
                            LineSeparator()
                            setting(L("Form"), value: visit.form.title, level: .form)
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

    private func setting(_ title: String, value: String, level: Level) -> some View {
        SettingLine(title: title, value: value) { self.level = level }
            .accessibilityIdentifier("list-setting-\(level.rawValue)")
    }

    private func choice(_ name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        ChoiceRow(isChosen: selected, choose: action) { Text(verbatim: name) }
    }
}
