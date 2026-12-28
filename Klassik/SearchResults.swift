import SwiftUI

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
