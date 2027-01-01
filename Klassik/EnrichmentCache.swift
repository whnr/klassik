extension Enrichment {
    /// The MusicBrainz work that a work is for sure.
    enum Identity: Equatable, Sendable {
        /// No tag and no listener gave an ID. A link that the lookup found by title is a guess.
        case withoutID
        /// The ID can be of a movement, and MusicBrainz has not named its whole work yet.
        case pending
        case certain(String)
    }

    /// What the lookups found and what the listener decided, as the file keeps it.
    struct Cache: Codable, Sendable {
        /// Files without a version can hold works as unmatched that nobody looked up.
        private(set) var version = 1
        /// Facts by the MusicBrainz ID that the tag or the search gave.
        var works: [String: WorkFacts] = [:]
        /// IDs that MusicBrainz does not know.
        var unknownIDs: Set<String> = []
        /// MusicBrainz IDs of works without one in the tags, by Klassik work ID: a clear match or the
        /// listener's choice.
        var links: [String: String] = [:]
        /// Matches that the listener must confirm once, by Klassik work ID.
        var candidates: [String: [WorkCandidate]] = [:]
        /// Klassik work IDs that found no match, or whose match the listener turned down.
        var unmatched: Set<String> = []
        /// MusicBrainz artist IDs by the composer name in the tags.
        var composerIDs: [String: String] = [:]
        var unknownComposers: Set<String> = []
        /// MusicBrainz IDs of undated works that Wikidata was asked about.
        var askedWikidata: Set<String> = []
        /// Klassik work IDs whose match the listener turned down. They are never looked up again.
        var rejected: Set<String> = []
        /// Klassik work IDs whose link the listener chose. A backup carries only these links.
        var confirmed: Set<String> = []

        init() {}

        /// A cache from an older version lacks the newer fields, and a field that this version does not know stays out.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            works = try values.decodeIfPresent([String: WorkFacts].self, forKey: .works) ?? [:]
            unknownIDs = try values.decodeIfPresent(Set<String>.self, forKey: .unknownIDs) ?? []
            links = try values.decodeIfPresent([String: String].self, forKey: .links) ?? [:]
            candidates = try values.decodeIfPresent([String: [WorkCandidate]].self, forKey: .candidates) ?? [:]
            unmatched = try values.decodeIfPresent(Set<String>.self, forKey: .unmatched) ?? []
            composerIDs = try values.decodeIfPresent([String: String].self, forKey: .composerIDs) ?? [:]
            unknownComposers = try values.decodeIfPresent(Set<String>.self, forKey: .unknownComposers) ?? []
            askedWikidata = try values.decodeIfPresent(Set<String>.self, forKey: .askedWikidata) ?? []
            rejected = try values.decodeIfPresent(Set<String>.self, forKey: .rejected) ?? []
            confirmed = try values.decodeIfPresent(Set<String>.self, forKey: .confirmed) ?? []
            // Up to 0.32.0 a failed list left the last open work of a composer unmatched without a request. The app
            // asks once more. A file that is too old to tell the listener's decisions apart keeps them all.
            if !values.contains(.version), values.contains(.rejected) { unmatched = rejected }
        }

        // MARK: Reading

        func link(of work: WorkIndex.Work) -> Link {
            if let id = WorkKind.musicBrainz.value(in: work.id) { return .tagged(id) }
            if let id = links[work.id] { return .found(id) }
            if let found = candidates[work.id] { return .candidates(found) }
            return unmatched.contains(work.id) ? .unmatched : .pending
        }

        func musicBrainzID(of work: WorkIndex.Work) -> String? {
            WorkKind.musicBrainz.value(in: work.id) ?? links[work.id]
        }

        func facts(of work: WorkIndex.Work) -> WorkFacts? {
            musicBrainzID(of: work).flatMap { works[$0] }
        }

        func identity(of work: WorkIndex.Work) -> Identity {
            switch link(of: work) {
            case .found where !confirmed.contains(work.id), .candidates, .unmatched, .pending: return .withoutID
            case .tagged(let id), .found(let id):
                if let facts = works[id] { return .certain(facts.id.lowercased()) }
                // MusicBrainz does not know the ID, so it cannot name another work.
                return unknownIDs.contains(id) ? .certain(id.lowercased()) : .pending
            }
        }

        func needsLookUp(_ work: WorkIndex.Work) -> Bool {
            switch link(of: work) {
            case .tagged(let id), .found(let id): works[id] == nil && !unknownIDs.contains(id)
            case .pending: true
            case .candidates, .unmatched: false
            }
        }

        /// Without an ID and a catalogue number there is nothing to search for (ADR 0011).
        func onlyListMatches(_ work: WorkIndex.Work) -> Bool {
            musicBrainzID(of: work) == nil && CatalogueNumber.find(in: work.title) == nil
        }

        /// True until Wikidata was asked for the missing date.
        func isUndated(_ facts: WorkFacts) -> Bool {
            facts.composed == nil && !askedWikidata.contains(facts.id)
        }

        mutating func applyDates(_ years: [String: Int], asked: [String]) {
            for key in works.keys {
                guard let facts = works[key], facts.composed == nil, let year = years[facts.id] else { continue }
                works[key]?.composed = YearSpan(year)
                works[key]?.source = .wikidata
            }
            askedWikidata.formUnion(asked)
        }

        // MARK: Decisions

        mutating func accept(_ id: String, for key: String) {
            candidates[key] = nil
            unmatched.remove(key)
            rejected.remove(key)
            links[key] = id
            confirmed.insert(key)
        }

        mutating func turnDown(_ key: String) {
            candidates[key] = nil
            links[key] = nil
            confirmed.remove(key)
            unmatched.insert(key)
            rejected.insert(key)
        }

        /// The next lookup asks again. A match that the listener confirmed stays.
        mutating func forget(_ work: WorkIndex.Work) {
            if let id = musicBrainzID(of: work) {
                works[id] = nil
                unknownIDs.remove(id)
                askedWikidata.remove(id)
            } else {
                candidates[work.id] = nil
                unmatched.remove(work.id)
                rejected.remove(work.id)
            }
        }
    }
}
