import SwiftUI

/// A page that a link pushes onto the stack of a tab. A page names its thing by ID, so that a page follows
/// the library when a sync changes it.
enum Page: Hashable, Sendable {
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
                .onAppear {
                    switch page {
                    case .work(let id), .sources(let id), .recording(let id, _), .rawTags(let id, _):
                        model.enrichment.prefer(work: id)
                    default: break
                    }
                }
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
