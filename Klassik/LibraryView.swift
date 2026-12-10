import SwiftUI

/// The Library place: the listener's own collection, as rows in the order the listener sets.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var pageCache = PageCache()
    /// Set while the edit sheet is up. The tab then selects a row on a tap and opens nothing.
    @State private var editor: LibraryEditor?
    /// The distance from the bottom of the list to the bottom of the screen: tab row and home indicator.
    @State private var listInset: CGFloat = 0

    var body: some View {
        let library = model.library
        let order = model.recordingOrder
        let rows = model.libraryRows.rows
        let people = model.people.bestKnown(in: library.index)
        let favourites = LibraryPage.Favourites(
            composers: order.favouriteComposers, performers: order.favouritePerformers,
            albums: order.favouriteAlbums, works: order.favouriteWorks, recordings: order.favouriteRecordings)
        let page = pageCache.page(
            for: PageKey(
                indexVersion: library.indexVersion, filterRevision: library.searchFilters.revision,
                favourites: favourites.signature, rows: rows,
                day: Calendar.current.startOfDay(for: .now), people: people)
        ) {
            LibraryPage(
                index: library.index, favourites: favourites, rows: rows, date: .now, pickDefaults: .standard,
                searchFilters: library.searchFilters, people: people)
        }
        ScrollViewReader { proxy in
            PageList {
                PullSyncLine(status: model.pullSync, library: library)
            } content: {
                ForEach(page.sections) { section in
                    LibrarySectionView(
                        section: section, isSelected: editor?.selected == section.id,
                        select: selection(of: section.id)
                    )
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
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
        .pageTitle(L("Library"))
        .toolbar {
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
        .sheet(
            isPresented: Binding(get: { editor != nil }, set: { if !$0 { editor = nil } })
        ) {
            if let editor { LibraryEditSheet(editor: editor, rows: rows, page: page) }
        }
        // The pull ends when the library is saved. The line goes on with the passes in the background.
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
        proxy.scrollTo(id, anchor: .top)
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

/// One row of the tab: a title, then a strip, tiles or the link list.
private struct LibrarySectionView: View {
    @Environment(AppNavigator.self) private var navigator
    let section: LibraryPage.Section
    var isSelected = false
    /// Set while the edit sheet is up: a tap selects the row, and no card or title opens a page.
    var select: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var textSize
    /// The width of the row, from screen edge to screen edge.
    @State private var rowWidth: CGFloat = 0

    private var edges: EdgeInsets { Layout.edges(side: .standard, timeline: false) }

    /// The width of a strip card. The strip width leaves out the page insets, so the next card shows up to the
    /// screen edge.
    private var cardWidth: CGFloat {
        LibraryStrip.cardWidth(stripWidth: rowWidth - edges.leading - edges.trailing, textSize: textSize)
    }

    var body: some View {
        content
            .accessibilityHidden(select != nil)
            .background {
                if isSelected { Rectangle().fill(Palette.tint.opacity(Layout.editSelectedTint)) }
            }
            .overlay {
                if let select {
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture(perform: select)
                        .accessibilityElement()
                        .accessibilityLabel(section.title ?? (section.pick == nil ? L("Link list") : L("Daily pick")))
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
                        .accessibilityIdentifier("library-row-\(section.kindName)")
                }
            }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title = section.title {
                head(title)
            }
            if let pick = section.pick {
                DailyPickView(pick: pick)
            } else if !section.links.isEmpty {
                links
                    .padding(.top, Layout.libraryLinksTop)
            } else if section.isTiles {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: Layout.libraryTileColumnGap, alignment: .top),
                        count: LibraryStrip.tileColumns(textSize: textSize)),
                    alignment: .leading, spacing: Layout.libraryTileRowGap
                ) {
                    ForEach(section.cards) { LibraryCardView(card: $0, look: section.look, width: nil) }
                }
                .padding(.leading, edges.leading)
                .padding(.trailing, edges.trailing)
                .padding(.bottom, Layout.libraryStripBottom)
            } else {
                // Every caption contributes to the strip height, including cards outside the viewport.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: Layout.libraryStripGap) {
                        ForEach(section.cards) {
                            LibraryCardView(card: $0, look: section.look, width: cardWidth)
                        }
                    }
                    .padding(.leading, edges.leading)
                    .padding(.trailing, edges.trailing)
                    .padding(.bottom, Layout.libraryStripBottom)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            rowWidth = $0
        }
    }

    @ViewBuilder
    private func head(_ title: String) -> some View {
        let label = HStack {
            Text(verbatim: title)
                .typeStyle(Layout.sectionHeading)
                .foregroundStyle(Palette.textPrimary)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if section.titlePage != nil {
                Image(systemName: "chevron.right")
                    .typeStyle(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.top, Layout.libraryHeadTop)
        .padding(.bottom, Layout.libraryHeadBottom)
        .padding(.leading, edges.leading)
        .padding(.trailing, edges.trailing)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        if let page = section.titlePage {
            Button {
                navigator.open(page, in: navigator.selection)
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("library-\(section.kindName)")
        } else {
            label.accessibilityAddTraits(.isHeader)
        }
    }

    private var links: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: Layout.libraryLinksGap, alignment: .top), count: 3),
            spacing: Layout.libraryLinksGap
        ) {
            ForEach(section.links) { link in
                let tile = VStack(alignment: .leading, spacing: 0) {
                    Text(link.count.localized())
                        .typeStyle(Layout.libraryLinkCount)
                        .foregroundStyle(Palette.textPrimary)
                    Text(verbatim: link.title)
                        .typeStyle(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                .padding(Layout.libraryLinkPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.fillQuiet, in: RoundedRectangle(cornerRadius: Layout.libraryLinkCorner))
                .contentShape(.rect)
                if let page = link.page {
                    Button {
                        navigator.open(page, in: navigator.selection)
                    } label: {
                        tile
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library-link-\(link.id)")
                } else {
                    tile
                }
            }
        }
        .padding(.leading, edges.leading)
        .padding(.trailing, edges.trailing)
    }
}

/// A card: a face or a cover, the full name in up to three lines, then its fact.
private struct LibraryCardView: View {
    @Environment(AppNavigator.self) private var navigator
    let card: LibraryPage.Card
    let look: LibraryPage.Look
    /// Nil in a grid of tiles, where the column sets the width.
    let width: CGFloat?
    /// The width that the column gives a tile.
    @State private var tileWidth: CGFloat?
    /// The point size of the name, scaled as `typeStyle` scales it.
    @ScaledMetric(relativeTo: Layout.libraryName.textStyle) private var nameSize = Layout.libraryName.size
    @Environment(\.legibilityWeight) private var legibilityWeight

    /// The name with break points only in the words that are wider than the card.
    private var name: String {
        // The measuring font matches the drawn one, also with Bold Text.
        let font = UIFont.systemFont(ofSize: nameSize, weight: legibilityWeight == .bold ? .semibold : .regular)
        return Hyphenation.soften(
            card.name, locale: Localization.shared.locale, width: width ?? tileWidth ?? .infinity, font: font)
    }

    /// The width of the picture: the strip sets it, or the column of a tile.
    private var pictureWidth: CGFloat { width ?? tileWidth ?? Layout.libraryCard }

    /// Initials scale with the face, never with the text size.
    private var initialsSize: CGFloat { pictureWidth * Layout.libraryInitials }

    private var isFace: Bool {
        switch card.picture {
        case .composer, .performer: true
        case .cover: false
        }
    }

    var body: some View {
        switch card.page {
        case .composer, .performer:
            PersonPageLink(page: card.page, disclosure: false) { content }
                .frame(width: width)
        default:
            Button {
                navigator.open(card.page, in: navigator.selection)
            } label: {
                content.contentShape(.rect)
            }
            .buttonStyle(.plain)
            .frame(width: width)
        }
    }

    private var content: some View {
        VStack(alignment: isFace && look == .faces ? .center : .leading, spacing: 0) {
            picture
                .aspectRatio(1, contentMode: .fit)
                .frame(width: width, height: width)
            VStack(alignment: isFace && look == .faces ? .center : .leading, spacing: 0) {
                Text(verbatim: name)
                    .typeStyle(Layout.libraryName)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(Layout.libraryNameLines)
                    .fixedSize(horizontal: false, vertical: true)
                LibraryCardFact(fact: card.fact)
            }
            .multilineTextAlignment(isFace && look == .faces ? .center : .leading)
            .padding(.top, Layout.libraryCaptionTop)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            tileWidth = $0
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library-card")
    }

    @ViewBuilder
    private var picture: some View {
        switch card.picture {
        case .composer(let name): FaceImage(name: name, isPerformer: false, initialsSize: initialsSize)
        case .performer(let name): FaceImage(name: name, isPerformer: true, initialsSize: initialsSize)
        case .cover(let song):
            CoverImage(song: song, points: pictureWidth)
                .clipShape(RoundedRectangle(cornerRadius: Layout.albumCorner))
        }
    }
}

/// Only tagged names stay on one line. Catalog facts need room for translations and large text sizes.
struct LibraryCardFact: View {
    let fact: LibraryPage.Card.Fact

    var body: some View {
        text
            .typeStyle(Layout.libraryFact)
            .foregroundStyle(Palette.textSecondary)
    }

    @ViewBuilder private var text: some View {
        switch fact {
        case .text(let text): Text(verbatim: text).lineLimit(1)
        case .label(let text): Text(verbatim: text)
        case .works(let count): Text(verbatim: L("%lld works", count: count))
        case .recordings(let count): Text(verbatim: L("%lld recordings", count: count))
        }
    }
}

/// A round picture of a person. It shows the kept picture at once, else the initials, and never waits for the
/// network (ADR 0059).
struct FaceImage: View {
    @Environment(AppModel.self) private var model
    let name: String
    let isPerformer: Bool
    var initialsSize: CGFloat? = nil
    @State private var loaded: UIImage?

    private var portrait: PersonPortrait? {
        isPerformer ? model.people.facts(ofPerformer: name)?.portrait : model.people.facts(ofComposer: name)?.portrait
    }

    var body: some View {
        let portrait = portrait
        let image = PortraitLoader.readySmall(portrait) ?? loaded
        Circle()
            .fill(Palette.fillQuiet)
            .overlay(alignment: .top) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    // A drawn text, not a Text view: UI tests list every Text of a scroll strip, also in hidden
                    // views, and the initials of a card beyond the strip edge are no screen text.
                    let initials = Text(verbatim: Self.initials(of: name))
                        .font(initialsSize.map { .system(size: $0) } ?? .footnote)
                        .foregroundStyle(Palette.textSecondary)
                    Canvas { context, size in
                        context.draw(initials, at: CGPoint(x: size.width / 2, y: size.height / 2))
                    }
                }
            }
            .clipShape(Circle())
            .accessibilityHidden(true)
            .task(id: portrait.map { "\(PortraitLoader.smallRevision($0)) \($0.url.absoluteString)" }) {
                guard let portrait, let found = await PortraitLoader.small(portrait), !Task.isCancelled else { return }
                loaded = found
            }
    }

    /// The capital letters that start the words of a name, at most two.
    static func initials(of name: String) -> String {
        String(name.split(separator: " ").compactMap { $0.first.flatMap { $0.isUppercase ? $0 : nil } }.prefix(2))
    }
}

/// Every composer, performer, classical album or recording of the library. The visit starts from what the link hands
/// over; reset filters keeps sort and Today.
struct ListPageView: View {
    @Environment(AppModel.self) private var model
    @State private var visit: ListPageVisit

    init(kind: ListPageKind, start: ListPageStart = .init()) {
        _visit = State(initialValue: ListPageVisit(kind: kind, start: start))
    }

    private var listener: ListPage.Listener {
        switch visit.kind {
        case .albums: return ListPage.Listener(albums: Set(model.recordingOrder.favouriteAlbums.map(\.id)))
        case .recordings:
            let starred = model.library.starredSongs
            return ListPage.Listener(isFavouriteRecording: { $0.isFavourite(starred: starred) })
        default: break
        }
        let performers = visit.kind == .performers
        // Best known divides by the median of the page's own kind of person, so each page reads only its own facts.
        return ListPage.Listener(
            people: Dictionary(
                ListPage.people(of: visit.kind, in: model.library.index).map {
                    let facts =
                        performers ? model.people.facts(ofPerformer: $0.name) : model.people.facts(ofComposer: $0.name)
                    return (
                        $0.name,
                        ListPage.Listener.Person(
                            years: facts?.years, isFavourite: model.recordingOrder.isFavourite(person: $0.name),
                            measures: .init(sitelinks: facts?.sitelinkCount, pageViews: facts?.pageViews))
                    )
                }, uniquingKeysWith: { first, _ in first }))
    }

    var body: some View {
        ListPageFrame(
            page: ListPage(
                index: model.library.index, listener: listener, visit: visit, date: .now,
                searchFilters: model.library.searchFilters, isSyncing: model.library.isSyncing),
            visit: $visit)
    }
}

/// The recordings that the listener marked.
struct FavouritesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let works = model.recordingOrder.favouriteWorks
        let favourites = model.recordingOrder.favouriteRecordings
        let albums = model.recordingOrder.favouriteAlbums
        let composers = model.recordingOrder.favouriteComposers
        let performers = model.recordingOrder.favouritePerformers
        PageList {
            ForEach(composers) { composer in
                PersonPageLink(page: .composer(composer.name)) {
                    MarkedTitle(title: composer.name, isFavourite: true).ink()
                }
                .personActions(composer.name)
                .accessibilityIdentifier("favourite-composer-row")
                .itemSeparator(
                    first: composer.id == composers.first?.id,
                    last: composer.id == composers.last?.id && performers.isEmpty && albums.isEmpty
                        && works.isEmpty && favourites.isEmpty)
            }
            ForEach(performers) { performer in
                PersonPageLink(page: .performer(performer.name)) {
                    MarkedTitle(title: performer.name, isFavourite: true).ink()
                }
                .personActions(performer.name)
                .accessibilityIdentifier("favourite-performer-row")
                .itemSeparator(
                    first: composers.isEmpty && performer.id == performers.first?.id,
                    last: performer.id == performers.last?.id && albums.isEmpty && works.isEmpty && favourites.isEmpty)
            }
            ForEach(albums) { album in
                NavigationLink(value: Page.album(album.id)) {
                    VStack(alignment: .leading) {
                        MarkedTitle(title: album.title, isFavourite: true).ink()
                        Text("Album").typeStyle(.subheadline).foregroundStyle(Palette.textSecondary)
                    }
                }
                .itemActions(album.item, downloads: true, favouriteAlbum: true)
                .accessibilityIdentifier("favourite-album-row")
                .itemSeparator(
                    first: composers.isEmpty && performers.isEmpty && album.id == albums.first?.id,
                    last: album.id == albums.last?.id && works.isEmpty && favourites.isEmpty)
            }
            ForEach(works) { work in
                WorkRow(work: work)
                    .itemSeparator(
                        first: composers.isEmpty && performers.isEmpty && albums.isEmpty && work.id == works.first?.id,
                        last: favourites.isEmpty && work.id == works.last?.id)
            }
            ForEach(favourites) { favourite in
                NavigationLink(value: Page.recording(work: favourite.work.id, recording: favourite.recording.id)) {
                    VStack(alignment: .leading) {
                        MarkedTitle(title: favourite.work.title, isFavourite: true)
                            .ink()
                        Text(favourite.work.composer)
                            .typeStyle(.subheadline)
                            .foregroundStyle(Palette.textSecondary)
                        RoleLines(lines: favourite.recording.principalNames, style: .subheadline)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
                .itemActions(
                    QueueItem(work: favourite.work, recording: favourite.recording), downloads: true, favourite: true
                )
                .accessibilityIdentifier("favourite")
                .itemSeparator(
                    first: composers.isEmpty && performers.isEmpty && albums.isEmpty && works.isEmpty
                        && favourite.id == favourites.first?.id,
                    last: favourite.id == favourites.last?.id)
            }
        }
        .overlay {
            if favourites.isEmpty && works.isEmpty && albums.isEmpty && composers.isEmpty && performers.isEmpty {
                ContentUnavailableView(
                    "No Favourites", systemImage: "star",
                    description: Text("Mark a person, work, recording or album as a favourite to see it here."))
            }
        }
        .pageTitle(L("Favourites"))
    }
}

extension LibraryPage.Favourites {
    /// The ids of every favourite, in order: the page changes when one of them does.
    fileprivate var signature: [String] {
        composers.map(\.id) + performers.map(\.id) + albums.map(\.id) + works.map(\.id) + recordings.map(\.id)
    }
}
