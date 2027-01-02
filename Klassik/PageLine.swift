import Foundation

/// A line keeps its identity and facts when a page changes form.
struct PageLine: Identifiable, Equatable, Sendable {
    enum Picture: Equatable, Sendable {
        case person(Person)
        case cover(Song?)
        case none
    }

    enum Count: Equatable, Sendable {
        case works(Int)
        case recordings(Int)
        case people(Int)
        /// The recordings of a work that pass Search's conditions, of all its recordings.
        case matching(Int, of: Int)

        var text: String {
            switch self {
            case .works(let count): WorkIndex.Recording.count(count, .work)
            case .recordings(let count): WorkIndex.Recording.count(count, .recording)
            case .matching(let count, let total):
                L("\(count) of \(WorkIndex.Recording.count(total, .recording)) match")
            // A value line shows its number alone, as values.js draws it.
            case .people(let count): count.localized()
            }
        }

        /// VoiceOver names what a bare number counts.
        var spoken: String {
            switch self {
            case .people(let count): L("\(count) people")
            default: text
            }
        }

        var number: Int {
            switch self {
            case .works(let count), .recordings(let count), .people(let count), .matching(let count, _): count
            }
        }
    }

    enum Destination: Equatable, Sendable {
        case composer(String)
        case performer(String)
        case work(String)
        case album(String)
        case recording(work: String, recording: String)
        case genre(String)
        /// A role line opens the people page that it names, with its conditions.
        case role(Page)
        /// An album that the classical filter keeps out has no page.
        case closedAlbum
    }

    var id: String
    var picture: Picture
    var name: String
    var facts: [String] = []
    var count: Count?
    var isFavourite = false
    var destination: Destination
    /// A further line under the facts, such as the track title that found a Search result.
    var note: String?
    /// Grouped lists draw children at the text column of their head.
    var children: [PageLine] = []
    /// A subRole stands indented under Performers.
    var isIndented = false

    var factsText: String { (facts + [count?.text].compactMap { $0 }).joined(separator: ", ") }

    /// A genre or role line: a name and a trailing count, with no favourite state.
    var isValue: Bool {
        switch destination {
        case .genre, .role: true
        default: false
        }
    }

    /// A value line shows the bare number, as values.js line does; a compact line names its unit.
    var shownCount: String? {
        guard let count else { return nil }
        return isValue ? count.number.localized() : count.text
    }

    /// VoiceOver reads what the form shows. A grid face shows only the name; a grid cover also shows its facts.
    /// A dimmed line says last that nothing of it is on this iPhone.
    func spokenValue(in form: ListPageForm, isDimmed: Bool = false) -> String {
        // values.js reads a value line as its name and the count with its unit.
        if isValue { return count?.spoken ?? "" }
        // A line without a page takes no favourite mark.
        let state = destination == .closedAlbum ? "" : isFavourite ? L("Favourite") : L("Not a favourite")
        let shown: String
        switch (form, picture) {
        case (.grid, .cover): shown = factsText
        case (.grid, _): shown = ""
        case (.compact, _): shown = count?.spoken ?? ""
        default: shown = [factsText, note ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        }
        return [state, shown, isDimmed ? RowDimming.spoken : ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    static func composer(_ composer: WorkIndex.Composer, listener: ListPage.Listener = .init()) -> PageLine {
        let line = PageLine(
            id: "composer|\(composer.name)", picture: .person(.composer(composer.name)), name: composer.name,
            count: .works(composer.works.count), destination: .composer(composer.name))
        return line.adding(listener.people[composer.name])
    }

    /// The app's own role words read as names in the facts, "Composer, Conductor". Tagged roles keep their spelling.
    static func performer(_ performer: WorkIndex.Performer, listener: ListPage.Listener = .init()) -> PageLine {
        let line = PageLine(
            id: "performer|\(performer.name)", picture: .person(.performer(performer.name)), name: performer.name,
            facts: performer.roles.map { $0.isAppWord ? Roles.word($0.label) : $0.label },
            count: .recordings(Set(performer.entries.map(\.id)).count), destination: .performer(performer.name))
        return line.adding(listener.people[performer.name])
    }

    /// The line of a person with what the listener data adds: the years, before the roles, and the favourite mark.
    func adding(_ person: ListPage.Listener.Person?) -> PageLine {
        guard let person else { return self }
        var line = self
        line.facts = [person.years].compactMap { $0?.replacing(" ", with: "\u{00A0}", maxReplacements: 1) } + line.facts
        line.isFavourite = person.isFavourite
        return line
    }

    /// An album reads its lead performer, then its year.
    static func album(_ album: WorkIndex.Album, isFavourite: Bool = false) -> PageLine {
        PageLine(
            id: "album|\(album.id)", picture: .cover(album.tracks.first), name: album.title,
            facts: [lead(of: album.recording)] + [album.year.map { String($0) }].compactMap { $0 },
            isFavourite: isFavourite, destination: .album(album.id))
    }

    /// A recording reads its composer, then its lead performer; a composer who leads is named once. Without a work tag
    /// the work is the album, so the album title shows.
    static func recording(
        _ recording: WorkIndex.Recording, work: WorkIndex.Work, isFavourite: Bool = false
    ) -> PageLine {
        let performer = lead(of: recording)
        return PageLine(
            id: "recording|\(recording.id)", picture: .cover(recording.songs.first), name: work.title,
            facts: [work.composer, performer == work.composer ? "" : performer].filter { !$0.isEmpty },
            isFavourite: isFavourite, destination: .recording(work: work.id, recording: recording.id))
    }

    /// A work has no cover and no lead performer, so it reads its composer and recordings.
    static func work(
        _ work: WorkIndex.Work, isFavourite: Bool = false, count: Count? = nil, note: String? = nil
    ) -> PageLine {
        PageLine(
            id: "work|\(work.id)", picture: .none, name: work.title, facts: [work.composer],
            count: count ?? .recordings(work.recordings.count), isFavourite: isFavourite,
            destination: .work(work.id), note: note)
    }

    /// A work in a Favourites group shows only its title. Each favourite recording under it reads its lead performer.
    static func member(
        _ work: WorkIndex.Work, isFavourite: Bool, recordings: [WorkIndex.Recording]
    ) -> PageLine {
        PageLine(
            id: "work|\(work.id)", picture: .none, name: work.title, isFavourite: isFavourite,
            destination: .work(work.id),
            children: recordings.map { recording in
                PageLine(
                    id: "recording|\(recording.id)", picture: .none, name: lead(of: recording), isFavourite: true,
                    destination: .recording(work: work.id, recording: recording.id))
            })
    }

    static func value(_ name: String, count: Count, destination: Destination) -> PageLine {
        let kind: String
        switch destination {
        case .genre: kind = "genre"
        default: kind = "role"
        }
        return PageLine(id: "\(kind)|\(name)", picture: .none, name: name, count: count, destination: destination)
    }

    /// The first conductor or soloist, else the album artist, as library.js lead gives it.
    private static func lead(of recording: WorkIndex.Recording) -> String {
        recording.performerNames.first ?? recording.songs.first?.displayAlbumArtist ?? recording.songs.first?.artist
            ?? L("Various artists")
    }
}
