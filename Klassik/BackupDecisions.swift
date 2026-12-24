import Foundation

/// The decisions of the listener about Wikidata and MusicBrainz matches, as a section of a full backup. Every other
/// fact in `person-facts.json` and `enrichment.json` comes back with a lookup, so it stays out of the file.
extension Backup {
    struct Decisions: Codable, Equatable, Sendable {
        /// The match that the listener chose, or "none" for "None of these".
        enum Match: Codable, Equatable, Sendable {
            case item(String)
            case noMatch

            private static let noMatchText = "none"

            init(from decoder: any Decoder) throws {
                let text = try decoder.singleValueContainer().decode(String.self)
                self = text == Self.noMatchText ? .noMatch : .item(text)
            }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                switch self {
                case .item(let id): try container.encode(id)
                case .noMatch: try container.encode(Self.noMatchText)
                }
            }
        }

        struct PersonDecision: Codable, Equatable, Sendable {
            /// The name as tagged.
            var name: String
            /// A Wikidata item, such as Q255.
            var wikidata: Match
        }

        struct WorkDecision: Codable, Equatable, Sendable {
            /// The Klassik work key, as in `favouriteWorks`.
            var key: String
            /// A MusicBrainz work ID.
            var musicBrainz: Match
        }

        /// A missing list means "no change" on import.
        var composers: [PersonDecision]?
        var performers: [PersonDecision]?
        var works: [WorkDecision]?
    }

    static func isWikidataItem(_ text: String) -> Bool {
        text.wholeMatch(of: /Q[1-9][0-9]*/) != nil
    }
}

extension Backup.Decisions {
    @MainActor
    init(people: PersonFactsStore, enrichment: Enrichment) {
        self.init(
            composers: people.decisions(.composer), performers: people.decisions(.performer),
            works: enrichment.decisions)
    }

    /// The decisions of the file win over a lookup and over an older decision about the same name or work. Other
    /// decisions of the device stay.
    @MainActor
    func restore(into people: PersonFactsStore, enrichment: Enrichment) {
        people.restore(composers ?? [], for: .composer)
        people.restore(performers ?? [], for: .performer)
        enrichment.restore(works ?? [])
    }

    /// The rules of `#Decisions` in the schema.
    func validate(at field: String) throws {
        for (list, decisions) in [("composers", composers), ("performers", performers)] {
            for (index, decision) in (decisions ?? []).enumerated() {
                let place = "\(field).\(list).\(index)"
                try Backup.text(decision.name, at: "\(place).name")
                if case .item(let id) = decision.wikidata, !Backup.isWikidataItem(id) {
                    throw BackupError.invalid("\(place).wikidata", .form)
                }
            }
        }
        for (index, decision) in (works ?? []).enumerated() {
            let place = "\(field).works.\(index)"
            try Backup.text(decision.key, at: "\(place).key")
            if case .item(let id) = decision.musicBrainz { try Backup.uuid(id, at: "\(place).musicBrainz") }
        }
    }
}

extension PersonResolution {
    init(_ match: Backup.Decisions.Match) {
        switch match {
        case .item(let qid): self = .person(qid)
        case .noMatch: self = .unknown
        }
    }
}

extension PersonFactsStore {
    /// What the listener decided for the tags of one kind, by name. A pick list that waits for an answer is no
    /// decision. A value that would break the schema stays out.
    func decisions(_ kind: Person.Kind) -> [Backup.Decisions.PersonDecision] {
        let tags: Set<String>
        switch kind {
        case .composer: tags = cache.chosen.union(cache.openChoices)
        case .performer: tags = cache.chosenPerformers
        }
        return tags.sorted().filter(Backup.isText).compactMap { tag in
            switch resolution(of: Person(kind: kind, tag: tag)) {
            case .person(let qid)? where Backup.isWikidataItem(qid):
                return Backup.Decisions.PersonDecision(name: tag, wikidata: .item(qid))
            case .unknown?:
                return Backup.Decisions.PersonDecision(name: tag, wikidata: .noMatch)
            default:
                return nil
            }
        }
    }
}

extension Enrichment {
    /// The matches that the listener confirmed or turned down, by work key.
    var decisions: [Backup.Decisions.WorkDecision] {
        cache.confirmed.union(cache.rejected).sorted().filter(Backup.isText).compactMap { key in
            if cache.rejected.contains(key) {
                return Backup.Decisions.WorkDecision(key: key, musicBrainz: .noMatch)
            }
            guard let id = Backup.musicBrainz(cache.links[key]) else { return nil }
            return Backup.Decisions.WorkDecision(key: key, musicBrainz: .item(id))
        }
    }
}
