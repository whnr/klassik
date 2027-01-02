import SwiftUI

/// The Library tab: the listener's own collection, as rows in the order the listener sets.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pageCache = PageCache()
    /// Set while the edit sheet is up. The tab then selects a row on a tap and opens nothing.
    @State private var editor: LibraryEditor?
    /// The distance from the bottom of the list to the bottom of the screen: tab row and home indicator.
    @State private var listInset: CGFloat = 0

    var body: some View {
        let library = model.library
        let rows = model.libraryRows.rows
        let people = model.people.bestKnown(in: library.index)
        let favourites = model.recordingOrder.favourites
        let page = pageCache.page(
            for: PageKey(
                indexVersion: library.indexVersion, filterRevision: library.searchFilters.revision,
                favourites: favourites.signature, rows: rows,
                day: Calendar.current.startOfDay(for: .now), people: people, onThisIPhone: model.onThisIPhone)
        ) {
            LibraryPage(
                index: library.index, favourites: favourites, rows: rows, date: .now, pickDefaults: .standard,
                searchFilters: library.searchFilters, people: people, onThisIPhone: model.onThisIPhone)
        }
        ScrollViewReader { proxy in
            PageList {
                // The row stays while the line is gone, so that a line that comes or goes moves no page that is
                // scrolled away from it.
                // Without a track, the read status below says why. The pill then has only the offline state.
                if model.libraryState != .missing || model.statusLine != nil {
                    StatusLine(bottom: Layout.statusBottom)
                        .pageEdges()
                        .listRowSeparator(.hidden)
                }
                ConnectOwnServerLine()
                switch model.libraryState {
                case .ready:
                    ForEach(page.sections) { section in
                        LibrarySectionView(
                            section: section, isSelected: editor?.selected == section.id,
                            select: selection(of: section.id)
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                    }
                case .reading, .missing:
                    if model.showsLibraryReadStatus {
                        LibraryReadStatus()
                            .pageEdges()
                            .listRowSeparator(.hidden)
                    }
                case .unknown:
                    EmptyView()
                }
            }
            // The last row scrolls above the edit sheet, so the row being edited stays in view. Content margins
            // would also pad the strips inside the rows.
            .safeAreaPadding(.bottom, sheetCover)
            // Measured outside the padding, so the padding does not move the measure.
            .onGeometryChange(for: CGFloat.self) {
                $0.safeAreaInsets.bottom
            } action: {
                listInset = $0
            }
            // A change can make rows above the selected one taller or shorter, so it scrolls back to the top.
            .onChange(of: editor?.selected) { scrollToSelected(proxy) }
            .onChange(of: rows) { scrollToSelected(proxy) }
        }
        .onChange(of: page.firstRowWorks(in: library.index), initial: true) { _, ids in
            model.enrichment.preferLibraryWorks(ids)
        }
        .toolbarTip(.libraryEdit, when: editor == nil && model.libraryState == .ready)
        .pageTitle(L("Library"))
        .toolbar {
            if BarProbe.current != .trailing {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // While the sheet is up, Edit keeps its place and shows as selected. A tap on it ends editing.
                    if editor == nil {
                        editButton
                    } else {
                        // A selected control takes the accent fill and its text colour, not the plain tint.
                        editButton
                            .buttonStyle(.borderedProminent)
                            .tint(Palette.accentFill)
                            .foregroundStyle(Palette.onAccent)
                    }
                    NavigationLink(value: Page.settings) {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("library-settings")
                }
            }
        }
        .sheet(
            isPresented: Binding(get: { editor != nil }, set: { if !$0 { editor = nil } })
        ) {
            if let editor { LibraryEditSheet(editor: editor, rows: rows, page: page) }
        }
        .refreshable { await model.pullToRefresh() }
    }
}

extension LibraryView {
    fileprivate var editButton: some View {
        Button("Edit") { editor = editor == nil ? LibraryEditor(rows: model.libraryRows) : nil }
            .accessibilityAddTraits(editor == nil ? [] : .isSelected)
            .accessibilityIdentifier("library-edit")
    }

    /// The part of the list that the edit sheet covers.
    fileprivate var sheetCover: CGFloat {
        guard let height = editor?.sheetHeight else { return 0 }
        return max(0, height - listInset)
    }

    /// The tap that selects a row, only while the edit sheet is up.
    fileprivate func selection(of id: String) -> (() -> Void)? {
        guard let editor else { return nil }
        return { editor.select(id) }
    }

    fileprivate func scrollToSelected(_ proxy: ScrollViewProxy) {
        guard let id = editor?.selected else { return }
        Motion.scroll(reduceMotion: reduceMotion) { proxy.scrollTo(id, anchor: .top) }
    }
}

/// What the page depends on. The page is built again only when this changes, not on every body pass.
private struct PageKey: Equatable {
    var indexVersion: Int
    var filterRevision: UUID
    var favourites: [String]
    var rows: [LibraryRowSetup]
    var day: Date
    var people: BestKnown.People
    var onThisIPhone: OnThisIPhone
}

/// Holds the last page, so that a body pass without a change does not build it again. It is not observed: a view
/// reads it only while it draws.
private final class PageCache {
    private var key: PageKey?
    private var page: LibraryPage?

    func page(for key: PageKey, build: () -> LibraryPage) -> LibraryPage {
        if let page, self.key == key { return page }
        let built = build()
        self.key = key
        page = built
        return built
    }
}

extension LibraryPage.Favourites {
    /// The ids of every favourite, in order: the page changes when one of them does.
    fileprivate var signature: [String] {
        composers.map(\.id) + performers.map(\.id) + albums.map(\.id) + works.map(\.id) + recordings.map(\.id)
            + uncredited.flatMap(\.recordings).map(\.id)
    }
}
