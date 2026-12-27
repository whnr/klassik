import SwiftUI

/// A page that a link pushes onto the stack of a place. A page names its thing by ID, so that a page follows
/// the library when a sync changes it.
enum Page: Hashable {
    case settings
    case composers(ListPageStart = .init())
    case performers(ListPageStart = .init())
    case favourites(ListPageStart = .init())
    case genres
    /// The roles of the library under the conditions that the page opens with.
    case roles(ListPageStart = .init())
    /// Search for one term, pushed by a genre line.
    case results(ResultsStart)
    case composer(String)
    case work(String)
    case recording(work: String, recording: String)
    case rawTags(work: String, recording: String)
    case sources(work: String)
    case performer(String)
    case albums(ListPageStart = .init())
    case recordings(ListPageStart = .init())
    case album(String)
    case dataEnrichment
    case worksToConfirm
    case worksWithoutMatch
    case classicalFilter
    case taggingGuide
    /// The albums that the guide counts as lacking a tag.
    case albumsToTag(GuideTag)
    case localStorage
    case serverConnection
    /// Sign-in to another server, from the Library of the sample server.
    case connect
    case swipeActions
    case diagnostics
    case licences
    /// The full text of one bundled licence, by its file.
    case licence(String)

    @MainActor init?(albumPart part: WorkIndex.Album.Part, in library: Library) {
        guard library.index.work(part.workID) != nil else { return nil }
        self = .recording(work: part.workID, recording: part.recordingID)
    }

    /// The person that a composer or performer page shows.
    var person: Person? {
        switch self {
        case .composer(let name): .composer(name)
        case .performer(let name): .performer(name)
        default: nil
        }
    }
}

typealias AppNavigator = Navigator<Page>

extension Library {
    /// A recording of the index, else a whole album: the pages of an album list name the album by its key.
    func recording(work workID: String, recording recordingID: String, playing: QueueItem? = nil) -> (
        work: WorkIndex.Work, recording: WorkIndex.Recording
    )? {
        // The queue can hold only some movements, in another client's order.
        if let playing, playing.work.id == workID, playing.recording.id == recordingID {
            return (playing.work, playing.recording)
        }
        if let work = index.work(workID), let recording = work.recordings.first(where: { $0.id == recordingID }) {
            return (work, recording)
        }
        return WorkKind.wholeAlbum.value(in: recordingID).flatMap { album($0) }.map { ($0.work, $0.recording) }
    }
}

extension Page {
    init(playing item: QueueItem) {
        let songs = item.recording.songs
        // A track without a composer has an album page only, also when the item holds part of the album.
        if let first = songs.first,
            item.recording.isAlbum || songs.contains(where: { $0.composerName == Song.unknownComposer })
        {
            self = .album(first.albumKey)
        } else {
            self = .recording(work: item.work.id, recording: item.recording.id)
        }
    }

    /// The short name that a back arrow gives to the page behind it.
    @MainActor func backTitle(in library: Library) -> String {
        let index = library.index
        switch self {
        case .settings: return L("Settings")
        case .composers: return L("Composers")
        case .performers: return L("Performers")
        case .favourites: return L("Favourites")
        case .genres: return L("Genres")
        case .roles: return L("Roles")
        case .results(let start): return start.term.name
        case .composer(let name): return name
        case .work(let id): return index.work(id)?.title ?? L("Work")
        case .recording(let work, let recording):
            return library.recording(work: work, recording: recording)?.work.title ?? L("Recording")
        case .rawTags: return L("Tags")
        case .sources: return L("Dates and Sources")
        case .performer(let name): return name
        case .albums: return L("Albums")
        case .recordings: return L("Recordings")
        case .album(let key): return library.album(key)?.title ?? L("Album")
        case .dataEnrichment: return L("Data Enrichment")
        case .worksToConfirm: return L("To Confirm")
        case .worksWithoutMatch: return L("No Match")
        case .classicalFilter: return L("Classical Filter")
        case .taggingGuide: return L("How to Tag")
        case .albumsToTag: return L("Albums to Tag")
        case .localStorage: return L("Local Storage")
        case .serverConnection: return L("Server Connection")
        case .connect: return L("Connect to Your Server")
        case .swipeActions: return L("Swipe Actions")
        case .diagnostics: return L("Diagnostics")
        case .licences: return L("Licences")
        case .licence(let file): return BundledLicence.named(file)?.name ?? L("Licence")
        }
    }
}

/// The long-press menu of a link: the actions of a person or of one recording, album or work.
enum LinkMenu {
    case person(String)
    case item(ItemMenu)
}

/// A person page needs decoded local pixels before the system starts its push transition. Only the tap decodes
/// them: a row that decodes the page picture ahead holds tens of megabytes for each person.
struct PersonPageLink<Label: View>: View {
    struct Accessibility {
        var label: String
        var value: String
        var identifier: String
    }

    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let page: Page
    var disclosure = true
    /// Metadata belongs to the actionable button, so a line exposes no separate accessibility container.
    var accessibility: Accessibility?
    /// What a long press shows. A list row takes a context menu on the row instead. A grid row or a Favourites work
    /// row holds several links, and a row menu would act on the first one, so each link is a menu of its own.
    var menu: LinkMenu?
    @ViewBuilder let label: Label
    @State private var opening = false

    var body: some View {
        if let accessibility {
            control
                .accessibilityLabel(accessibility.label)
                .accessibilityValue(accessibility.value)
                .accessibilityIdentifier(accessibility.identifier)
        } else {
            control
        }
    }

    @ViewBuilder private var control: some View {
        switch menu {
        case .person(let name):
            let actions = PersonActions(name: name, order: model.recordingOrder)
            if actions.actions.isEmpty {
                button
            } else {
                menuControl { PersonActionButtons(actions: actions) }
            }
        case .item(let item):
            menuControl { ItemMenuItems(menu: item) }
        case nil:
            button
        }
    }

    private var button: some View {
        Button(action: open) { content }
            .buttonStyle(.plain)
    }

    private func menuControl(@ViewBuilder items: () -> some View) -> some View {
        Menu {
            items()
        } label: {
            content
        } primaryAction: {
            open()
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
    }

    private var content: some View {
        Group {
            if disclosure {
                DisclosureRow { label }
            } else {
                label
            }
        }
        .contentShape(.rect)
    }

    private func open() {
        guard !opening else { return }
        opening = true
        let place = navigator.selection
        let stack = navigator.pages(in: place)
        Task {
            await model.preparePortrait(for: page)
            opening = false
            guard navigator.selection == place, navigator.pages(in: place) == stack else { return }
            navigator.open(page, in: place)
        }
    }
}

/// Counts and carets must stay at the trailing edge when a title wraps.
struct DisclosureRow<Label: View>: View {
    @ViewBuilder let label: Label

    var body: some View {
        HStack(spacing: Layout.rowGap) {
            label
                .labeledContentStyle(TrailingValue())
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .typeStyle(.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textTertiary)
                .accessibilityHidden(true)
        }
    }
}

/// The label wraps in its own column and the value keeps the trailing column. The value
/// wraps under the label only when it does not fit beside a label of `Layout.listCompactNameShare` of the width.
struct TrailingValue: LabeledContentStyle {
    var alignment: VerticalAlignment = .firstTextBaseline

    func makeBody(configuration: Configuration) -> some View {
        Columns(alignment: alignment) {
            configuration.label
            configuration.content.foregroundStyle(.secondary)
        }
    }

    private struct Columns: SwiftUI.Layout {
        let alignment: VerticalAlignment

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            frames(width: proposal.width, subviews: subviews).size
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews).frames) {
                subview.place(
                    at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                    proposal: ProposedViewSize(frame.size))
            }
        }

        /// Compact people lines centre their count beside the name, as the disclosure caret does.
        private func frames(width: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
            guard let name = subviews.first else { return (.zero, []) }
            guard subviews.count > 1 else {
                let size = name.sizeThatFits(ProposedViewSize(width: width, height: nil))
                return (CGSize(width: width ?? size.width, height: size.height), [CGRect(origin: .zero, size: size)])
            }
            let count = subviews[1]
            let counted = count.sizeThatFits(.unspecified)
            let gap = Layout.rowGap
            let total = width ?? (name.sizeThatFits(.unspecified).width + gap + counted.width)
            if counted.width + gap <= total * (1 - Layout.listCompactNameShare) {
                let room = ProposedViewSize(width: total - counted.width - gap, height: nil)
                let named = name.sizeThatFits(room)
                let nameGuide = name.dimensions(in: room)[alignment]
                let countGuide = count.dimensions(in: .unspecified)[alignment]
                let guide = max(nameGuide, countGuide)
                let nameFrame = CGRect(origin: CGPoint(x: 0, y: guide - nameGuide), size: named)
                let countFrame = CGRect(
                    origin: CGPoint(x: total - counted.width, y: guide - countGuide), size: counted)
                return (CGSize(width: total, height: max(nameFrame.maxY, countFrame.maxY)), [nameFrame, countFrame])
            }
            let named = name.sizeThatFits(ProposedViewSize(width: total, height: nil))
            let wrapped = count.sizeThatFits(ProposedViewSize(width: total, height: nil))
            let top = named.height + Layout.rowLineGap
            let countFrame = CGRect(origin: CGPoint(x: total - wrapped.width, y: top), size: wrapped)
            return (
                CGSize(width: total, height: countFrame.maxY),
                [CGRect(origin: .zero, size: named), countFrame]
            )
        }
    }
}

/// What a page about one thing of the library shows.
enum PageContent {
    case composer(WorkIndex.Composer)
    case performer(WorkIndex.Performer)
    case work(WorkIndex.Work)
    case recording(WorkIndex.Work, WorkIndex.Recording)
    case album(WorkIndex.Album)
}

extension Page {
    /// Reads the thing of the page from the library at each call, so a page that opens again shows no old copy. Nil
    /// when the library no longer holds the thing, and for a page that names none.
    @MainActor func content(in library: Library, playing: QueueItem? = nil) -> PageContent? {
        let index = library.index
        switch self {
        case .composer(let name): return index.composer(named: name).map { .composer($0) }
        case .performer(let name): return index.performer(named: name).map { .performer($0) }
        case .work(let id), .sources(let id): return index.work(id).map { .work($0) }
        case .recording(let work, let recording), .rawTags(let work, let recording):
            return library.recording(work: work, recording: recording, playing: playing)
                .map { .recording($0.work, $0.recording) }
        case .album(let key): return library.album(key).map { .album($0) }
        default: return nil
        }
    }
}

extension AppModel {
    /// Only local decoding can delay a push. The first image pass must never block browsing on a network request.
    func preparePortrait(for page: Page) async {
        guard let person = page.person, let portrait = people.facts(of: person)?.portrait,
            PortraitLoader.ready(portrait) == nil
        else { return }
        let local = PortraitLoader.stored({ _ in throw URLError(.notConnectedToInternet) }, in: { .pictures })
        _ = await PortraitLoader.load(portrait, screen: PortraitLoader.deviceScreen, fetch: local, opening: true)
    }
}

/// The view of a page. A page whose thing a sync has removed says so.
struct PageView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let page: Page

    var body: some View {
        let library = model.library
        let index = library.index
        switch page {
        case .settings:
            SettingsView()
        case .composers(let start):
            ListPageView(kind: .composers, start: start)
        case .performers(let start):
            ListPageView(kind: .performers, start: start)
        case .albums(let start):
            ListPageView(kind: .albums, start: start)
        case .recordings(let start):
            ListPageView(kind: .recordings, start: start)
        case .favourites(let start):
            ListPageView(kind: .favourites, start: start)
        case .genres:
            ListPageView(kind: .genres)
        case .roles(let start):
            ListPageView(kind: .roles, start: start)
        case .results(let start):
            ResultsPageView(start: start)
        case .composer, .performer, .work, .sources, .recording, .rawTags, .album:
            libraryPage
        case .dataEnrichment:
            EnrichmentStatusView()
        case .worksToConfirm:
            WorkListView(title: L("To Confirm"), works: model.enrichment.summary(of: index).toConfirm)
        case .worksWithoutMatch:
            WorkListView(title: L("No Match"), works: model.enrichment.summary(of: index).unmatched)
        case .classicalFilter:
            ClassicalFilterView(openGuide: { navigator.open(.taggingGuide, in: navigator.selection) })
        case .taggingGuide:
            TaggingGuideView(library: library, albumsToTag: Page.albumsToTag)
        case .albumsToTag(let tag):
            AlbumsToTagView(tag: tag, index: index)
        case .localStorage:
            LocalStorageView()
        case .serverConnection:
            ServerConnectionView()
        case .connect:
            ConnectOwnServerView()
        case .swipeActions:
            SwipeSettingsView()
        case .diagnostics:
            DiagnosticsView()
        case .licences:
            LicencesView()
        case .licence(let file):
            if let licence = BundledLicence.named(file) {
                LicenceTextView(licence: licence)
            } else {
                Gone()
            }
        }
    }

    @ViewBuilder private var libraryPage: some View {
        switch page.content(in: model.library, playing: model.playback.item) {
        case .composer(let composer):
            ComposerPage(composer: composer)
        case .performer(let performer):
            PerformerPage(performer: performer)
        case .work(let work):
            if case .sources = page { WorkSourcesView(work: work) } else { WorkView(work: work) }
        case .recording(let work, let recording):
            if case .rawTags = page {
                RawTagsView(work: work, recording: recording)
            } else {
                RecordingView(work: work, recording: recording)
            }
        case .album(let album):
            RecordingView(work: album.work, recording: album.recording, album: album)
        case nil:
            Gone()
        }
    }
}

private struct Gone: View {
    var body: some View {
        ContentUnavailableView("Page Not Found", systemImage: "questionmark.folder")
    }
}

/// A page as the URL of a link inside text, such as a name in a role line. Text runs cannot hold an action, so the
/// page that shows the text opens the page of the URL.
enum PageLink {
    static let scheme = "klassik-page"

    static func url(_ page: Page) -> URL? {
        let target: (host: String, id: String)
        switch page {
        case .composer(let name): target = ("composer", name)
        case .performer(let name): target = ("performer", name)
        case .album(let key): target = ("album", key)
        default: return nil
        }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = target.host
        parts.queryItems = [URLQueryItem(name: "id", value: target.id)]
        return parts.url
    }

    static func page(_ url: URL) -> Page? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme == scheme,
            let value = parts.queryItems?.first(where: { $0.name == "id" })?.value
        else { return nil }
        switch parts.host {
        case "composer": return .composer(value)
        case "performer": return .performer(value)
        case "album": return .album(value)
        default: return nil
        }
    }
}
