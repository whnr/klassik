import Foundation

/// The raw value is the stored name of a Library row's page form.
enum ListPageForm: String, Codable, CaseIterable, Sendable {
    case grid, rich, compact, grouped

    var title: String {
        switch self {
        case .grid: L("Grid")
        case .rich: L("Rich list")
        case .compact: L("Compact list")
        case .grouped: L("Grouped list")
        }
    }
}

enum ListPageSort: CaseIterable {
    case az, best, heard, newest, year

    /// The sort of a Library row, where a page can take it, as the row link of library.js hands it. Other row sorts,
    /// Newest added included, open the page in its standard sort.
    init?(_ sort: LibrarySort) {
        switch sort {
        case .az: self = .az
        case .best: self = .best
        case .heard: self = .heard
        case .random, .newest: return nil
        }
    }

    var title: String {
        switch self {
        case .az: L("A to Z")
        case .best: L("Best known")
        case .heard: L("Last heard")
        case .newest: L("Newest added")
        case .year: L("Year")
        }
    }
}

enum ListPageKind: CaseIterable {
    case composers, performers, albums, recordings, favourites, genres, roles

    /// What the page, its filter sheet and the links to it need to know about one kind.
    struct Traits {
        /// What an empty library shows in place of the lines.
        struct EmptyText {
            var title: String.LocalizationValue
            var message: String.LocalizationValue
        }

        /// What A to Z compares, as the sentence names it.
        enum NameSort { case name, title, work }

        var title: String.LocalizationValue
        /// The standard form comes first.
        var forms: [ListPageForm] = []
        /// The standard sort comes first.
        var sorts: [ListPageSort]
        var nameSort: NameSort
        /// What the count at the start of the sentence names.
        var noun: WorkIndex.Recording.Noun
        /// What the count of the filter sheet names, as list.js resultsCount does.
        var sheetNoun: WorkIndex.Recording.Noun
        /// The switches after the scopes of the filter sheet.
        var filterSwitches: [Search.Term]
        /// Nil for Favourites, whose sentence says that it shows none.
        var empty: EmptyText?

        var defaultForm: ListPageForm? { forms.first }
    }

    var traits: Traits {
        switch self {
        case .composers:
            Traits(
                title: "Composers", forms: [.rich, .compact, .grid], sorts: [.az, .best, .heard], nameSort: .name,
                noun: .composerTitle, sheetNoun: .composer, filterSwitches: [.onThisIPhone, .favourites, .neverHeard],
                empty: .init(title: "No composers yet", message: "Composers in your library appear here."))
        case .performers:
            Traits(
                title: "Performers", forms: [.rich, .compact, .grid], sorts: [.az, .best, .heard], nameSort: .name,
                noun: .performerTitle, sheetNoun: .performer,
                filterSwitches: [.onThisIPhone, .favourites, .neverHeard],
                empty: .init(title: "No performers yet", message: "Performers in your library appear here."))
        case .albums:
            Traits(
                title: "Albums", forms: [.grid, .rich], sorts: [.newest, .az, .year, .heard], nameSort: .title,
                noun: .albumTitle, sheetNoun: .albumTitle, filterSwitches: [.onThisIPhone, .favourites, .neverHeard],
                empty: .init(title: "No albums yet", message: "Albums in your library appear here."))
        case .recordings:
            Traits(
                title: "Recordings", forms: [.rich, .grid], sorts: [.heard, .az], nameSort: .work,
                noun: .recordingTitle, sheetNoun: .recordingTitle,
                filterSwitches: [.onThisIPhone, .favourites, .neverHeard],
                empty: .init(title: "No recordings yet", message: "Recordings in your library appear here."))
        // Every line is a favourite, so the sheet offers no such switch.
        case .favourites:
            Traits(
                title: "Favourites", forms: [.grouped], sorts: [.az, .best], nameSort: .name,
                noun: .favouriteShown, sheetNoun: .result, filterSwitches: [.onThisIPhone, .neverHeard])
        // A genre or a role has no state of its own.
        case .genres:
            Traits(
                title: "Genres", sorts: [.az], nameSort: .name, noun: .genreTitle, sheetNoun: .genreTitle,
                filterSwitches: [.onThisIPhone],
                empty: .init(title: "No genres yet", message: "Genres in your library appear here."))
        case .roles:
            Traits(
                title: "Roles", sorts: [.az], nameSort: .name, noun: .roleTitle, sheetNoun: .roleTitle,
                filterSwitches: [.onThisIPhone],
                empty: .init(title: "No roles yet", message: "Roles in your library appear here."))
        }
    }

    /// A page of people shows faces in its grid and takes the people of a random row.
    var isPeople: Bool { self == .composers || self == .performers }

    /// The page to open. Genres takes no start.
    func page(_ start: ListPageStart = .init()) -> Page {
        switch self {
        case .composers: .composers(start)
        case .performers: .performers(start)
        case .albums: .albums(start)
        case .recordings: .recordings(start)
        case .favourites: .favourites(start)
        case .genres: .genres
        case .roles: .roles(start)
        }
    }
}
