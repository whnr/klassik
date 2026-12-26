import Foundation

/// The Library tab as data: the sections that the rows of the setup give, with their titles, cards and fact lines.
/// Views only draw it. The stored Daily pick keeps its identity through library updates and app launches.
struct LibraryPage {
    /// What the listener marked, as the listener data holds it.
    struct Favourites {
        var composers: [WorkIndex.Composer] = []
        var performers: [WorkIndex.Performer] = []
        var albums: [WorkIndex.Album] = []
        var works: [WorkIndex.Work] = []
        var recordings: [RecordingOrder.Favourite] = []
        /// Favourite recordings without a composer, on albums that are no favourite themselves.
        var uncredited: [WorkIndex.UncreditedPart] = []
    }

    struct Card: Identifiable {
        enum Fact: Hashable {
            case text(String)
            /// A catalog text must keep its full height, including translated kind labels.
            case label(String)
            // Keep the quantity for catalog plural selection when the view draws it.
            case works(Int)
            case recordings(Int)
        }

        enum Picture {
            case composer(String)
            case performer(String)
            /// The cover of this track's album.
            case cover(Song?)
        }

        var id: String
        var name: String
        /// One kind for the whole row.
        var fact: Fact
        var picture: Picture
        var page: Page
    }

    struct Link: Identifiable {
        var id: String
        var title: String
        var count: Int
        /// Nil for a link whose page the app does not have yet.
        var page: Page?
    }

    /// One piece of the Daily pick sentence: plain text, or a name that opens a page.
    enum Piece: Equatable {
        case text(String)
        case name(String, Page)

        var string: String {
            switch self {
            case .text(let text), .name(let text, _): text
            }
        }
    }

    /// The Daily pick: one complete recording or album, as a sentence and a cover.
    struct Pick {
        var title: String
        var composer: String?
        var lead: String?
        var cover: Song?
        /// The recording or album that the title and the cover open, never its work.
        var page: Page
        var sentence: [Piece]
    }

    /// The pictures of a row: faces for people, covers for the rest, both for a mixed row.
    enum Look { case faces, covers, mixed }

    struct Section: Identifiable {
        var id: String
        /// The stored name of the row kind: it names the title button for tests and VoiceOver.
        var kindName: String
        /// Nil for the link list, which has no heading.
        var title: String?
        /// The page behind the title, when the app has one.
        var titlePage: Page?
        var hint: String?
        var look: Look = .covers
        var isTiles = false
        var cards: [Card] = []
        var links: [Link] = []
        /// Set for the Daily pick, which has no heading.
        var pick: Pick?
    }

    private(set) var sections: [Section] = []

    /// Link pages that the app does not have yet stay hidden, so that a tile never leads nowhere. A flag shows them
    /// for the work that builds those pages. Nothing sets it yet: the app builds the page with the default, and only
    /// the page model tests pass `true`.
    init(
        index: WorkIndex, favourites: Favourites, rows: [LibraryRowSetup], date: Date,
        calendar: Calendar = .current, unbuiltLinks: Bool = false, pickDefaults: UserDefaults? = nil,
        searchFilters: SearchFilters? = nil, people: BestKnown.People = .init(), onThisIPhone: OnThisIPhone = .nothing
    ) {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        let dayKey = "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
        let filters =
            rows.contains { !$0.conditions.isEmpty }
            ? searchFilters ?? SearchFilters(index: index, onThisIPhone: onThisIPhone) : nil
        for row in rows {
            let section: Section?
            switch row.kind {
            case .links:
                // The Genres tile counts the lines of its page, which the search terms give.
                let genres =
                    row.links.contains("genres")
                    ? (searchFilters ?? SearchFilters(index: index)).genres(matching: []).count : 0
                section = Self.linkList(
                    row, index: index, favourites: favourites, genres: genres, includesUnbuilt: unbuiltLinks)
            case .composers, .performers, .recordings, .albums, .favourites, .added, .heard, .iphone:
                section = Self.strip(
                    row, index: index, favourites: favourites, dayKey: dayKey, filters: filters, people: people,
                    onThisIPhone: onThisIPhone)
            case .pick:
                section = Self.dailyPick(row, index: index, dayKey: dayKey, defaults: pickDefaults)
            // Saved searches wait for their own work and keep their place in the setup. Works stay under their
            // composer, so a Works row from an older build falls away.
            case .saved, .works:
                section = nil
            }
            if let section,
                !(section.cards.isEmpty && section.links.isEmpty && section.pick == nil && section.hint == nil)
            {
                sections.append(section)
            }
        }
    }

    // MARK: First composer

    /// The composers that Onboarding offers, and whom the people pass looks up first: the ones with the most works.
    /// The index lists no Unknown Composer among its composers.
    static func firstComposers(in index: WorkIndex) -> [WorkIndex.Composer] {
        let ordered = index.composers.sorted {
            if $0.works.count != $1.works.count { return $0.works.count > $1.works.count }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return Array(ordered.prefix(10))
    }

    /// The Composers row of Onboarding. Nil without a composer.
    static func firstComposerRow(in index: WorkIndex) -> Section? {
        let cards = firstComposers(in: index).map { composerItem($0).card }
        guard !cards.isEmpty else { return nil }
        return Section(
            id: LibraryRowKind.composers.rawValue, kindName: LibraryRowKind.composers.rawValue, title: L("Composers"),
            titlePage: .composers(), look: .faces, cards: cards)
    }

    // MARK: Daily pick

    static let dailyPickKey = "library.dailyPick"

    /// Keep only today's identity. A library update must not replace an available pick during the same day.
    private static func dailyPick(
        _ row: LibraryRowSetup, index: WorkIndex, dayKey: String, defaults: UserDefaults?
    ) -> Section? {
        let stored = defaults?.dictionary(forKey: dailyPickKey) as? [String: String]
        if stored?["day"] != dayKey { defaults?.removeObject(forKey: dailyPickKey) }
        var candidates: [(key: String, pick: () -> Pick)] = []
        for work in index.composers.flatMap(\.works) {
            for recording in work.recordings where !recording.isAlbum && recording.isComplete {
                candidates.append(
                    (
                        "recording|\(recording.id)",
                        {
                            Self.makePick(
                                title: work.title, composer: work.composer, recording: recording,
                                page: .recording(work: work.id, recording: recording.id))
                        }
                    ))
            }
        }
        for album in index.albums where album.isComplete {
            candidates.append(
                (
                    "album|\(album.id)",
                    {
                        Self.makePick(
                            title: album.title, composer: album.composer, recording: album.recording,
                            page: .album(album.id))
                    }
                ))
        }
        guard !candidates.isEmpty else { return nil }
        // A fixed order, so that the seed alone decides.
        candidates.sort { $0.key < $1.key }
        var generator = SeededGenerator(seed: dayKey)
        let retained = stored?["day"] == dayKey ? candidates.first { $0.key == stored?["identity"] } : nil
        let chosen = retained ?? candidates[Int(generator.next() % UInt64(candidates.count))]
        defaults?.set(["day": dayKey, "identity": chosen.key], forKey: dailyPickKey)
        return Section(
            id: row.id, kindName: row.kind.rawValue, title: nil, titlePage: nil, pick: chosen.pick())
    }

    private static func makePick(title: String, composer: String, recording: WorkIndex.Recording, page: Page) -> Pick {
        let composer = composer.isEmpty || composer == Song.unknownComposer ? nil : composer
        let lead = recording.performerNames.first
        return Pick(
            title: title, composer: composer, lead: lead, cover: recording.songs.first, page: page,
            sentence: sentence(title: title, composer: composer, lead: lead, page: page))
    }

    /// One whole string for each case, never built from parts. The names stand in as marks and come back as pieces.
    static func sentence(title: String, composer: String?, lead: String?, page: Page) -> [Piece] {
        let marks = ["\u{1}T\u{1}", "\u{1}C\u{1}", "\u{1}L\u{1}"]
        let text: String
        switch (composer, lead) {
        case (nil, nil): text = L("Today from your library: \(marks[0]).")
        case (_?, nil): text = L("Today from your library: \(marks[0]) by \(marks[1]).")
        case (nil, _?): text = L("Today from your library: \(marks[0]), with \(marks[2]).")
        case (_?, _?): text = L("Today from your library: \(marks[0]) by \(marks[1]), with \(marks[2]).")
        }
        let names: [(mark: String, name: String, page: Page)] = [
            (marks[0], title, page),
            (marks[1], composer ?? "", .composer(composer ?? "")),
            (marks[2], lead ?? "", .performer(lead ?? "")),
        ]
        var found: [(range: Range<String.Index>, name: String, page: Page)] = []
        for entry in names {
            if let range = text.range(of: entry.mark) { found.append((range, entry.name, entry.page)) }
        }
        found.sort { $0.range.lowerBound < $1.range.lowerBound }
        var pieces: [Piece] = []
        var rest = text.startIndex
        for item in found {
            if rest < item.range.lowerBound { pieces.append(.text(String(text[rest..<item.range.lowerBound]))) }
            pieces.append(.name(item.name, item.page))
            rest = item.range.upperBound
        }
        if rest < text.endIndex { pieces.append(.text(String(text[rest...]))) }
        return pieces
    }

    // MARK: Strips

    private struct Item {
        var card: Card
        var recordings: [String]
        /// The name of a performer item: a role term asks what that person did.
        var performer: String?
        /// The newest `created` of its tracks, or nil when the server gave none.
        var added: String?
        /// Heard when more than half the movements of a recording have a server play count.
        var isHeard = false
        /// The newest play of what the item stands for; nil when the server gave no date.
        var lastHeard: Date?
        /// The album of a whole album card. Its own recordings decide whether it is heard, as on the Albums page.
        var album: WorkIndex.Album?
        /// The card stands for the recordings without a composer on its album, so a favourite among them marks it.
        var isPart = false
    }

    /// The favourites as the cards of a row name them.
    private struct Marks {
        var cards: Set<String>
        var uncredited: Set<String>

        init(_ favourites: Favourites) {
            cards = Set(
                favourites.composers.map { "composer|\($0.name)" }
                    + favourites.performers.map { "performer|\($0.name)" }
                    + favourites.albums.map { "album|\($0.id)" } + favourites.works.map { "work|\($0.id)" }
                    + favourites.recordings.map { "recording|\($0.id)" })
            uncredited = Set(favourites.uncredited.flatMap(\.recordings).map(\.id))
        }

        func state(of item: Item) -> Search.ItemState {
            let hasFavouritePart = item.isPart && item.recordings.contains { uncredited.contains($0) }
            return Search.ItemState(
                isFavourite: cards.contains(item.card.id) || hasFavouritePart,
                isHeard: item.album?.isHeard ?? item.isHeard)
        }
    }

    private static func strip(
        _ row: LibraryRowSetup, index: WorkIndex, favourites: Favourites, dayKey: String, filters: SearchFilters?,
        people: BestKnown.People, onThisIPhone: OnThisIPhone
    ) -> Section {
        let items = filteredItems(
            row, index: index, favourites: favourites, filters: filters, onThisIPhone: onThisIPhone)
        let look: Look =
            switch row.kind {
            case .composers, .performers: .faces
            case .favourites: .mixed
            default: .covers
            }
        let measures = row.kind == .composers ? people.composers : people.performers
        let scores = row.sort == .best ? BestKnown.scores(measures) : [:]
        let ordered = order(items, by: row.sort, seed: "\(dayKey)|\(row.id)", scores: scores)
        let cards = Array(ordered.prefix(Self.limit(of: row))).map(\.card)
        return Section(
            id: row.id, kindName: row.kind.rawValue, title: title(of: row),
            titlePage: titlePage(of: row, today: cards.map(\.name)),
            hint: row.kind == .iphone && cards.isEmpty ? L("Recordings that you download or play show here.") : nil,
            look: look, isTiles: row.form == .tiles,
            cards: cards)
    }

    /// The source before conditions or the display limit. The filter picker stays inside this source.
    private static func sourceItems(
        _ row: LibraryRowSetup, index: WorkIndex, favourites: Favourites, onThisIPhone: OnThisIPhone
    ) -> [Item] {
        var items: [Item]
        switch row.kind {
        case .composers:
            items = index.composers.map(composerItem)
        case .performers:
            items = index.performers.map(performerItem)
        case .recordings:
            items = index.composers.flatMap(\.works).flatMap { work in
                work.recordings.map { recordingItem(work: work, recording: $0) }
            }
        case .heard:
            items = heardItems(index)
        case .iphone:
            let whole = index.albums.filter { $0.recordingIDs.count > 1 && onThisIPhone.isWhole($0) }
            let grouped = Set(whole.flatMap(\.recordingIDs))
            items =
                whole.map(albumItem)
                + albumOnlyItems(index) { onThisIPhone.isWhole($0) && !grouped.contains($0.id) }
                + index.composers.flatMap(\.works).flatMap { work in
                    work.recordings.filter { onThisIPhone.isWhole($0) && !grouped.contains($0.id) }
                        .map { recordingItem(work: work, recording: $0) }
                }
        case .albums:
            items = index.albums.map(albumItem)
        case .added:
            // An album without a date from the server is not "recently" anything.
            items = index.albums.map(albumItem).filter { $0.added != nil }
        default:
            items = mixed(favourites)
        }
        if row.kind == .heard || row.sort == .heard { items = items.filter(\.isHeard) }
        return items
    }

    private static func filteredItems(
        _ row: LibraryRowSetup, index: WorkIndex, favourites: Favourites, filters: SearchFilters?,
        onThisIPhone: OnThisIPhone
    ) -> [Item] {
        let items = sourceItems(row, index: index, favourites: favourites, onThisIPhone: onThisIPhone)
        guard !row.conditions.isEmpty, let filters else { return items }
        let filter = ItemFilter(row.searchConditions, filters: filters)
        let marks = Marks(favourites)
        return items.filter { item in
            filter.keeps(recordings: item.recordings, performer: item.performer) { marks.state(of: item) }
        }
    }

    /// Counts source items, including those beyond the row's display limit.
    static func matchingCount(
        _ row: LibraryRowSetup, index: WorkIndex, favourites: Favourites, filters: SearchFilters? = nil,
        onThisIPhone: OnThisIPhone = .nothing
    ) -> Int {
        filteredItems(
            row, index: index, favourites: favourites,
            filters: filters ?? SearchFilters(index: index, onThisIPhone: onThisIPhone), onThisIPhone: onThisIPhone
        ).count
    }

    /// The source items as the rows of the filter sheet, so that its terms count items as `matchingCount` does.
    static func filterPool(
        _ row: LibraryRowSetup, index: WorkIndex, favourites: Favourites, filters: SearchFilters? = nil,
        onThisIPhone: OnThisIPhone = .nothing
    ) -> Search.Pool {
        let items = sourceItems(row, index: index, favourites: favourites, onThisIPhone: onThisIPhone)
        var people: [Int: String] = [:]
        for (position, item) in items.enumerated() { people[position] = item.performer }
        let marks = row.searchConditions.askItem ? Marks(favourites) : nil
        return (filters ?? SearchFilters(index: index)).pool(
            rows: items.map(\.recordings), people: people, states: marks.map { items.map($0.state(of:)) } ?? [])
    }

    private static func limit(of row: LibraryRowSetup) -> Int {
        let allowed = row.form == .tiles ? [3, 6, 9] : [6, 9, 12]
        return allowed.contains(row.count) ? row.count : 9
    }

    private static func order(_ items: [Item], by sort: LibrarySort, seed: String, scores: [String: Double]) -> [Item] {
        switch sort {
        case .random:
            var generator = SeededGenerator(seed: seed)
            return items.shuffled(using: &generator)
        case .newest:
            // A stable sort: items without a date keep their order, after the dated ones.
            return items.enumerated().sorted {
                switch ($0.element.added, $1.element.added) {
                case (let a?, let b?): a != b ? a > b : $0.offset < $1.offset
                case (nil, _?): false
                case (_?, nil): true
                case (nil, nil): $0.offset < $1.offset
                }
            }.map(\.element)
        case .heard:
            // A stable sort: a heard item without a date keeps its order, after the dated ones.
            return items.enumerated().sorted {
                switch ($0.element.lastHeard, $1.element.lastHeard) {
                case (let a?, let b?): a != b ? a > b : $0.offset < $1.offset
                case (nil, _?): false
                case (_?, nil): true
                case (nil, nil): $0.offset < $1.offset
                }
            }.map(\.element)
        case .best:
            return items.sorted {
                let a = scores[$0.card.name]
                let b = scores[$1.card.name]
                if a != b { return (a ?? -1) > (b ?? -1) }
                return $0.card.name.localizedStandardCompare($1.card.name) == .orderedAscending
            }
        case .az:
            return items.sorted { $0.card.name.localizedStandardCompare($1.card.name) == .orderedAscending }
        }
    }

    // MARK: Items

    private static func composerItem(_ composer: WorkIndex.Composer) -> Item {
        let heard = heardState(of: composer.works.flatMap(\.recordings))
        return Item(
            card: Card(
                id: "composer|\(composer.name)", name: composer.name, fact: .works(composer.works.count),
                picture: .composer(composer.name), page: .composer(composer.name)),
            recordings: composer.works.flatMap(\.recordings).map(\.id),
            added: nil, isHeard: heard.isHeard, lastHeard: heard.last)
    }

    private static func performerItem(_ performer: WorkIndex.Performer) -> Item {
        let heard = heardState(of: performer.entries.map(\.recording))
        return Item(
            card: Card(
                id: "performer|\(performer.name)", name: performer.name,
                fact: .recordings(performer.entries.count), picture: .performer(performer.name),
                page: .performer(performer.name)),
            recordings: performer.entries.map { $0.recording.id }, performer: performer.name,
            added: nil, isHeard: heard.isHeard, lastHeard: heard.last)
    }

    private static func workItem(_ work: WorkIndex.Work) -> Item {
        let reference = work.recordings.first
        let heard = heardState(of: work.recordings)
        return Item(
            card: Card(
                id: "work|\(work.id)", name: work.title, fact: .text(work.composer),
                picture: .cover(reference?.songs.first), page: .work(work.id)),
            recordings: work.recordings.map(\.id), added: reference.flatMap(added(of:)), isHeard: heard.isHeard,
            lastHeard: heard.last)
    }

    private static func recordingItem(work: WorkIndex.Work, recording: WorkIndex.Recording) -> Item {
        let heard = heardState(of: [recording])
        return Item(
            card: Card(
                id: "recording|\(recording.id)", name: work.title, fact: lead(of: recording),
                picture: .cover(recording.songs.first), page: .recording(work: work.id, recording: recording.id)),
            recordings: [recording.id], added: added(of: recording), isHeard: heard.isHeard, lastHeard: heard.last)
    }

    private static func albumItem(_ album: WorkIndex.Album) -> Item {
        let heard = heardState(of: [album.recording])
        return Item(
            card: Card(
                id: "album|\(album.id)", name: album.title, fact: lead(of: album.recording),
                picture: .cover(album.tracks.first), page: .album(album.id)),
            recordings: album.recordingIDs, added: album.added, isHeard: heard.isHeard, lastHeard: heard.last,
            album: album)
    }

    /// Recently heard shows what the player shows: the album when the listener heard the album, else the recording.
    /// An album of several recordings counts as heard when more than half of them were; its recordings then never
    /// show alone. The server keeps no record of how a play began, so the plays decide.
    private static func heardItems(_ index: WorkIndex) -> [Item] {
        let recordings = index.composers.flatMap(\.works).flatMap { work in
            work.recordings.map { (work: work, recording: $0) }
        }
        let byID = Dictionary(
            (recordings.map(\.recording) + index.albumOnlyWorks.flatMap(\.recordings)).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        var grouped = Set<String>()
        var items: [Item] = []
        for album in index.albums {
            var item = albumItem(album)
            let parts = item.recordings.compactMap { byID[$0] }
            guard parts.count > 1, parts.filter(\.isHeard).count * 2 > parts.count else { continue }
            let heard = heardState(of: parts)
            item.isHeard = heard.isHeard
            item.lastHeard = heard.last
            grouped.formUnion(item.recordings)
            items.append(item)
        }
        return items
            + albumOnlyItems(index) { $0.isHeard && !grouped.contains($0.id) }
            + recordings.filter { !grouped.contains($0.recording.id) }
            .map { recordingItem(work: $0.work, recording: $0.recording) }
    }

    private static func albumOnlyItems(
        _ index: WorkIndex, where isIncluded: (WorkIndex.Recording) -> Bool
    ) -> [Item] {
        index.uncreditedParts(where: isIncluded).map(uncreditedItem)
    }

    /// The card is the album's, but the item holds only the recordings without a composer: conditions and dates must
    /// not come from the rest of the album.
    private static func uncreditedItem(_ part: WorkIndex.UncreditedPart) -> Item {
        let heard = heardState(of: part.recordings)
        var item = albumItem(part.album)
        item.album = nil
        item.isPart = true
        item.recordings = part.recordings.map(\.id)
        item.added = part.recordings.compactMap(added(of:)).max()
        item.isHeard = heard.isHeard
        item.lastHeard = heard.last
        return item
    }

    /// An item is heard when one of its recordings is; its date is the newest play of those.
    private static func heardState(of recordings: [WorkIndex.Recording]) -> (isHeard: Bool, last: Date?) {
        let heard = recordings.filter(\.isHeard)
        return (!heard.isEmpty, heard.compactMap(\.lastHeard).max())
    }

    /// Composers, performers, albums, works, recordings: faces and covers in one row, each with its kind.
    private static func mixed(_ favourites: Favourites) -> [Item] {
        var items = favourites.composers.map(composerItem).map { relabelled($0, L("Composer")) }
        items += favourites.performers.map(performerItem).map { relabelled($0, L("Performer")) }
        items += favourites.albums.map(albumItem).map { relabelled($0, L("Album")) }
        items += favourites.uncredited.map(uncreditedItem).map { relabelled($0, L("Album")) }
        items += favourites.works.map(workItem).map { relabelled($0, L("Work")) }
        items += favourites.recordings.map { recordingItem(work: $0.work, recording: $0.recording) }
            .map { relabelled($0, L("Recording")) }
        return items
    }

    private static func relabelled(_ item: Item, _ fact: String) -> Item {
        var item = item
        item.card.fact = .label(fact)
        return item
    }

    /// The first conductor or soloist, else the album artist, which tells recordings apart.
    private static func lead(of recording: WorkIndex.Recording) -> Card.Fact {
        if let name = recording.performerNames.first { return .text(name) }
        let song = recording.songs.first
        if let name = song?.displayAlbumArtist ?? song?.artist { return .text(name) }
        return .label(L("Various artists"))
    }

    /// `created` is an ISO 8601 date in the one form that the server writes, so the text compares as the date does.
    private static func added(of recording: WorkIndex.Recording) -> String? {
        recording.songs.compactMap(\.created).max()
    }

    // MARK: Titles

    /// The title of a row; `LibraryTitles` holds the rules.
    static func title(of row: LibraryRowSetup) -> String { LibraryTitles.title(of: row) }

    /// The page behind a row title, in the row's page form, with the row's conditions and its sort where the page
    /// offers it. A random people row hands the people that it shows today, as the row link of library.js does. Only
    /// people pages draw Today. The Daily pick and the link list have no title.
    private static func titlePage(of row: LibraryRowSetup, today: [String]) -> Page? {
        let people = row.kind == .composers || row.kind == .performers
        let start = ListPageStart(
            conditions: (row.kind == .iphone ? [.init(terms: [.onThisIPhone])] : []) + row.searchConditions,
            sort: ListPageSort(row.sort),
            today: people && row.sort == .random ? today : [], form: row.page)
        return switch row.kind {
        case .composers: .composers(start)
        case .performers: .performers(start)
        case .favourites: .favourites(start)
        // A Newest added row hands no sort, so Albums opens in its standard sort: newest added first.
        case .albums, .added: .albums(start)
        // Recordings has no link tile: only these row titles reach it.
        case .recordings, .heard, .iphone: .recordings(start)
        default: nil
        }
    }

    // MARK: Links

    private static func linkList(
        _ row: LibraryRowSetup, index: WorkIndex, favourites: Favourites, genres: Int, includesUnbuilt: Bool
    ) -> Section {
        let favouriteCount =
            favourites.composers.count + favourites.performers.count + favourites.albums.count
            + favourites.works.count + favourites.recordings.count + favourites.uncredited.count
        let known: [String: Link] = [
            "composers": Link(id: "composers", title: L("Composers"), count: index.composers.count, page: .composers()),
            "favourites": Link(id: "favourites", title: L("Favourites"), count: favouriteCount, page: .favourites()),
            "albums": Link(
                id: "albums", title: L("Albums"), count: index.albums.count, page: .albums()),
            "performers": Link(
                id: "performers", title: L("Performers"), count: index.performers.count,
                page: .performers()),
            "works": Link(
                id: "works", title: L("Works"), count: index.composers.reduce(0) { $0 + $1.works.count }, page: nil),
            "genres": Link(id: "genres", title: L("Genres"), count: genres, page: .genres),
            // A tile counts the lines of its page. Only a list that holds the tile pays for them.
            "roles": Link(
                id: "roles", title: L("Roles"),
                count: row.links.contains("roles")
                    ? RolesPage.lines(index: index, conditions: [], filters: nil).count : 0,
                page: .roles()),
            "playlists": Link(id: "playlists", title: L("Playlists"), count: 0, page: nil),
        ]
        let links = row.links.compactMap { known[$0] }.filter { includesUnbuilt || $0.page != nil }
        return Section(id: row.id, kindName: row.kind.rawValue, title: nil, titlePage: nil, links: links)
    }
}

/// A repeatable shuffle: the same seed gives the same order. The seed is the day and the row, so a row keeps its
/// cards for a day and draws new ones the next day.
nonisolated struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    /// FNV-1a over the seed text, then SplitMix64 steps. `hashValue` differs between launches, so it cannot seed this.
    init(seed: String) {
        state = seed.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
