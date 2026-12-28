import Foundation

extension LibraryRowKind {
    /// What the tab, the titles and the edit sheet need to know about one kind of row. The texts are catalog keys,
    /// so that a title can be read in any language.
    struct Traits {
        /// A sort that the settings offer, with the title of a row in this sort where one phrase reads well.
        struct Sort {
            var sort: LibrarySort
            var title: String.LocalizationValue?

            init(_ sort: LibrarySort, title: String.LocalizationValue? = nil) {
                self.sort = sort
                self.title = title
            }
        }

        var title: String.LocalizationValue
        /// The title of a row that only the Favourites term narrows. Another kind takes the term as its qualifier.
        var favouriteTitle: String.LocalizationValue?
        /// The line under the title in Add row. Nil for a kind that Add row does not offer.
        var summary: String.LocalizationValue?
        var source = LibrarySource.library
        /// What Source and the start of the subtitle name. Without it, Source names the title.
        var sourceTitle: String.LocalizationValue?
        var look: LibraryPage.Look
        /// A new row starts with the first one.
        var sorts: [Sort] = []
        /// A new row starts with the first one.
        var forms: [LibraryForm] = [.covers, .tiles]
        /// The page that the title opens.
        var listPage: ListPageKind?

        /// The sort of a new row. A kind without a choice never reads it.
        var startSort: LibrarySort { sorts.first?.sort ?? .random }
    }

    var traits: Traits {
        switch self {
        case .pick:
            Traits(
                title: "Daily pick", summary: "One recording a day, as a sentence", sourceTitle: "Whole library",
                look: .pick, forms: [.covers])
        case .composers:
            Traits(
                title: "Composers", favouriteTitle: "Favourite composers",
                summary: "Faces, with their number of works", source: .composers, look: .faces,
                sorts: [
                    .init(.random), .init(.best, title: "Best known composers"), .init(.az, title: "Composers A to Z"),
                ],
                forms: [.faces], listPage: .composers)
        case .performers:
            Traits(
                title: "Performers", favouriteTitle: "Favourite performers",
                summary: "Faces, with their number of recordings", source: .performers, look: .faces,
                sorts: [
                    .init(.random), .init(.best, title: "Best known performers"),
                    .init(.az, title: "Performers A to Z"),
                ],
                forms: [.faces], listPage: .performers)
        // Works stay under their composer: only an older build made such a row.
        case .works:
            Traits(
                title: "Works", source: .works, look: .covers,
                sorts: [.init(.random), .init(.az, title: "Works A to Z"), .init(.newest, title: "Newest works")])
        case .recordings:
            Traits(
                title: "Recordings", favouriteTitle: "Favourite recordings",
                summary: "Covers, with their lead performer", source: .recordings, look: .covers,
                sorts: [
                    .init(.random), .init(.az, title: "Recordings A to Z"), .init(.newest, title: "Newest recordings"),
                ],
                listPage: .recordings)
        case .albums:
            Traits(
                title: "Albums", favouriteTitle: "Favourite albums", summary: "Covers, newest first", source: .albums,
                look: .covers,
                sorts: [.init(.newest), .init(.random, title: "Random albums"), .init(.az, title: "Albums A to Z")],
                listPage: .albums)
        // Faces and covers do not fit one grid, so the row stays a strip.
        case .favourites:
            Traits(
                title: "Favourites", summary: "Faces and covers, mixed", look: .mixed,
                sorts: [
                    .init(.random), .init(.az, title: "Favourites A to Z"), .init(.newest, title: "Newest favourites"),
                ],
                forms: [.covers], listPage: .favourites)
        case .added:
            Traits(
                title: "Recently added", summary: "Covers of what you added last", sourceTitle: "Albums",
                look: .covers, sorts: [.init(.newest), .init(.random), .init(.az)], listPage: .albums)
        case .heard:
            Traits(
                title: "Recently heard", summary: "Covers of what you played last", sourceTitle: "Recordings",
                look: .covers, sorts: [.init(.heard), .init(.random), .init(.az)], listPage: .recordings)
        // A saved search waits for its own work, so Add row does not offer it.
        case .saved:
            Traits(title: "Saved search", look: .covers, listPage: .recordings)
        case .links:
            Traits(
                title: "Link list", summary: "Tiles with counts, a way into each page", look: .links, forms: [.tiles])
        case .iphone:
            Traits(
                title: "On this iPhone", summary: "Covers, newest first", sourceTitle: "On this iPhone",
                look: .covers, sorts: [.init(.newest), .init(.random), .init(.az)], listPage: .recordings)
        }
    }
}
