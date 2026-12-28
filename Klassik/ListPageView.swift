import SwiftUI

/// Every composer, performer, classical album or recording of the library, or every favourite. The visit starts from
/// what the link hands over; reset filters keeps sort and Today.
struct ListPageView: View {
    @Environment(AppModel.self) private var model
    @State private var visit: ListPageVisit

    init(kind: ListPageKind, start: ListPageStart = .init()) {
        _visit = State(initialValue: ListPageVisit(kind: kind, start: start))
    }

    private var listener: ListPage.Listener {
        let order = model.recordingOrder
        switch visit.kind {
        case .albums: return ListPage.Listener(albums: Set(order.favouriteAlbums.map(\.id)))
        // A value line has no favourite state.
        case .genres, .roles: return ListPage.Listener()
        case .recordings:
            let starred = model.library.starredSongs
            return ListPage.Listener(isFavouriteRecording: { $0.isFavourite(starred: starred) })
        case .favourites:
            let starred = model.library.starredSongs
            return ListPage.Listener(
                people: people(.composer), albums: Set(order.favouriteAlbums.map(\.id)),
                isFavouriteRecording: { $0.isFavourite(starred: starred) }, performers: people(.performer),
                works: Set(order.favouriteWorks.map(\.id)))
        case .composers: return ListPage.Listener(people: people(.composer))
        case .performers: return ListPage.Listener(people: people(.performer))
        }
    }

    /// Best known divides by the median of one kind of person, so each kind reads only its own facts.
    private func people(_ kind: Person.Kind) -> [String: ListPage.Listener.Person] {
        let index = model.library.index
        let people = kind == .performer ? ListPage.performers(in: index) : ListPage.composers(in: index)
        return Dictionary(
            people.map {
                let facts = model.people.facts(of: Person(kind: kind, tag: $0.name))
                return (
                    $0.name,
                    ListPage.Listener.Person(
                        years: facts?.years, isFavourite: model.recordingOrder.isFavourite(person: $0.name),
                        measures: .init(sitelinks: facts?.sitelinkCount, pageViews: facts?.pageViews))
                )
            }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        ListPageFrame(
            page: ListPage(
                index: model.library.index, listener: listener, visit: visit, date: .now,
                searchFilters: model.library.searchFilters, isSyncing: model.library.isSyncing),
            visit: $visit)
    }
}
