import Foundation

/// A line keeps its identity and facts when a page changes form.
struct PageLine: Identifiable, Equatable {
    enum Picture: Equatable {
        case person(String, performer: Bool)
        case cover(Song?)
        case none
    }

    enum Count: Equatable {
        case works(Int)
        case recordings(Int)
        case people(Int)

        var text: String {
            switch self {
            case .works(let count): WorkIndex.Recording.count(count, "work")
            case .recordings(let count): WorkIndex.Recording.count(count, "recording")
            case .people(let count): L("\(count) people").replacing(" ", with: "\u{00A0}", maxReplacements: 1)
            }
        }
    }

    enum Destination: Equatable {
        case composer(String)
        case performer(String)
        case album(String)
        case recording(work: String, recording: String)
        case genre(String)
        case role(String)
    }

    var id: String
    var picture: Picture
    var name: String
    var facts: [String] = []
    var count: Count?
    var isFavourite = false
    var destination: Destination
    /// Grouped lists draw children at the text column of their head.
    var children: [PageLine] = []

    var factsText: String { (facts + [count?.text].compactMap { $0 }).joined(separator: ", ") }

    /// VoiceOver reads what the form shows. A grid face shows only the name; a grid cover also shows its facts.
    func spokenValue(in form: ListPageForm) -> String {
        let state = isFavourite ? L("Favourite") : L("Not a favourite")
        let shown: String
        switch (form, picture) {
        case (.grid, .cover): shown = factsText
        case (.grid, _): shown = ""
        case (.compact, _): shown = count?.text ?? ""
        default: shown = factsText
        }
        return [state, shown].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    static func composer(_ composer: WorkIndex.Composer, listener: ListPage.Listener = .init()) -> PageLine {
        let person = listener.people[composer.name]
        return PageLine(
            id: "composer|\(composer.name)", picture: .person(composer.name, performer: false), name: composer.name,
            facts: [person?.years].compactMap { $0?.replacing(" ", with: "\u{00A0}", maxReplacements: 1) },
            count: .works(composer.works.count),
            isFavourite: person?.isFavourite == true, destination: .composer(composer.name))
    }

    static func performer(
        _ performer: WorkIndex.Performer, index: WorkIndex, listener: ListPage.Listener = .init()
    ) -> PageLine {
        let person = listener.people[performer.name]
        return PageLine(
            id: "performer|\(performer.name)", picture: .person(performer.name, performer: true), name: performer.name,
            facts: [person?.years].compactMap { $0?.replacing(" ", with: "\u{00A0}", maxReplacements: 1) }
                + taggedRoles(of: performer.name, index: index),
            count: .recordings(Set(performer.entries.map(\.id)).count),
            isFavourite: person?.isFavourite == true, destination: .performer(performer.name))
    }

    static func album(_ album: WorkIndex.Album, isFavourite: Bool = false) -> PageLine {
        PageLine(
            id: "album|\(album.id)", picture: .cover(album.tracks.first), name: album.title,
            facts: [lead(of: album.recording)].compactMap { $0 }, isFavourite: isFavourite,
            destination: .album(album.id))
    }

    static func recording(
        _ recording: WorkIndex.Recording, work: WorkIndex.Work, isFavourite: Bool = false
    ) -> PageLine {
        PageLine(
            id: "recording|\(recording.id)", picture: .cover(recording.songs.first), name: work.title,
            facts: [work.composer, lead(of: recording)].compactMap { $0 }.filter { !$0.isEmpty },
            isFavourite: isFavourite, destination: .recording(work: work.id, recording: recording.id))
    }

    static func value(_ name: String, count: Count, destination: Destination) -> PageLine {
        let kind: String
        switch destination {
        case .genre: kind = "genre"
        default: kind = "role"
        }
        return PageLine(id: "\(kind)|\(name)", picture: .none, name: name, count: count, destination: destination)
    }

    private static func lead(of recording: WorkIndex.Recording) -> String? {
        recording.performerNames.first ?? recording.songs.first?.displayAlbumArtist ?? recording.songs.first?.artist
    }

    /// Counts recordings, so repeated movement tags cannot give one role extra weight.
    private static func taggedRoles(of name: String, index: WorkIndex) -> [String] {
        var roles: [String: [String: Set<String>]] = [:]
        var appLabels = Set<String>()
        for recording in index.composers.flatMap(\.works).flatMap(\.recordings) {
            for contributor in recording.songs.flatMap({ $0.contributors ?? [] }) where contributor.artist.name == name
            {
                let role = contributor.role.lowercased()
                let label = role == "performer" ? contributor.subRole ?? "" : role
                guard !label.isEmpty else { continue }
                if role != "performer" { appLabels.insert(label.lowercased()) }
                roles[label.lowercased(), default: [:]][label, default: []].insert(recording.id)
            }
        }
        let counted = roles.map { key, spellings in
            let label =
                spellings.keys.sorted {
                    let a = spellings[$0]?.count ?? 0
                    let b = spellings[$1]?.count ?? 0
                    return a == b ? $0 < $1 : a > b
                }.first ?? key
            return (key: key, label: label, count: Set(spellings.values.flatMap { $0 }).count)
        }
        return counted.sorted {
            $0.count == $1.count ? $0.key < $1.key : $0.count > $1.count
        }.map { appLabels.contains($0.key) ? roleWord($0.key) : $0.label }
    }

    /// The app's own role words read as names in a facts line, "Composer, Conductor", while tagged roles keep their
    /// spelling. The catalog keeps them lower case for use inside sentences.
    private static func roleWord(_ role: String) -> String {
        let word = Roles.displayLabel(role)
        return word.prefix(1).uppercased(with: Localization.shared.locale) + word.dropFirst()
    }
}
