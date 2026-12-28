import SwiftUI

/// Composers, works, albums, then performers, each in its own section. A recording shows only inside its
/// work, so Albums holds only albums. Each result is the Rich list line of its list page.
struct SearchResults: View {
    /// The sentence of the Results page names its conditions and ends with "reset filters".
    struct Filtered {
        /// The sentence of `ResultsPage`, without the reset link.
        var sentence: String
        /// Nil without conditions.
        var reset: (() -> Void)?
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
    @State private var folds = SectionFolds()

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
            SearchNoMatch()
        }
        section("Composers", lines.composers) { _ in SearchRow() }
        section("Works", lines.works) { SearchRow(work: $0.destination.work.flatMap { works[$0] }) }
        section("Albums", lines.albums) { SearchRow(album: $0.destination.album.flatMap { albums[$0] }) }
        section("Performers", lines.performers) { _ in SearchRow() }
    }

    /// "13 results: 9 Works, 4 Albums." opens the results, under the pinned find row; a section of one reads singular.
    /// The Results page adds its conditions and "reset filters", as a list page does.
    private func sentence(_ lines: Search.Lines) -> some View {
        SummaryLine(
            sentence: filtered?.sentence ?? lines.sentence, counts: lines.linkedCounts, sections: lines.sectionRows,
            isEmpty: lines.total == 0, identifier: filtered == nil ? "search-summary" : "list-summary", proxy: proxy,
            folds: $folds, reset: filtered?.reset)
    }

    @ViewBuilder
    private func section(_ title: String, _ lines: [PageLine], row: @escaping (PageLine) -> SearchRow) -> some View {
        if !lines.isEmpty {
            Section {
                FoldHeading(
                    title: title, section: title, count: lines.count, top: Layout.sectionTop, folds: $folds)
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

/// The line in place of results when nothing matches.
struct SearchNoMatch: View {
    var body: some View {
        Text("No work, name or album matches.")
            .typeStyle(.subheadline)
            .foregroundStyle(Palette.textSecondary)
            .listRowSeparator(.hidden)
            .pageEdges(top: Layout.searchNoMatchTop)
            .accessibilityIdentifier("search-no-match")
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
