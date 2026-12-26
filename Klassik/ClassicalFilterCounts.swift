import Foundation

extension ClassicalFilter {
    /// A term of the picker with the albums that pass after a tap on it. A term in use counts the albums that pass now.
    struct Choice: Identifiable, Equatable, Sendable {
        let term: Term
        let count: Int
        var id: Term { term }
    }

    /// What the parts of the filter do, in albums. Each condition counts within what the conditions before it leave.
    struct Steps: Equatable, Sendable {
        /// The albums that a term adds to the other terms of its condition. The first term of a condition has none.
        var added: [Term: Int] = [:]
        /// Set when "has a work" keeps less than half of what the conditions before it leave.
        var loss: Loss?
    }

    struct Loss: Equatable, Sendable {
        let kept: Int
        let before: Int
    }

    /// The tags of a server library that the filter reads. Most tracks of a library share their tags with many others,
    /// so it holds each combination of tags once, and a count need not read every track.
    struct AlbumTags: Sendable {
        private struct Album {
            /// The tracks of each combination, by its position in `tags`.
            var tracks: [Int: Int] = [:]
            var trackCount = 0
        }

        private let genres: [String]
        private let tags: [Tags]
        private let albums: [Album]

        init(_ songs: [Song]) {
            var folding = GenreFolding()
            var tags: [Tags] = []
            var positions: [Tags: Int] = [:]
            var albums: [String: Album] = [:]
            for song in songs {
                let own = Tags(of: song, folding: &folding)
                let position = positions[own] ?? tags.count
                if position == tags.count {
                    positions[own] = position
                    tags.append(own)
                }
                albums[song.albumKey, default: Album()].tracks[position, default: 0] += 1
                albums[song.albumKey, default: Album()].trackCount += 1
            }
            self.tags = tags
            self.albums = Array(albums.values)
            genres = ClassicalFilter.genres(of: songs)
        }

        func steps(of filter: ClassicalFilter) -> Steps {
            var steps = Steps()
            /// The tags that pass the conditions so far.
            var reached = tags.map { _ in true }
            var before = albums.count
            for condition in filter.conditions {
                let held = condition.terms.map { term in tags.map { term.matches($0) } }
                /// The tags that pass this condition too. `left` is a term that does not count.
                func passing(without left: Int? = nil) -> [Bool] {
                    tags.indices.map { tag in
                        reached[tag] && held.indices.contains { $0 != left && held[$0][tag] }
                    }
                }
                let now = passing()
                let kept = count(now)
                for (position, term) in condition.terms.enumerated().dropFirst() {
                    steps.added[term] = kept - count(passing(without: position))
                }
                if steps.loss == nil, condition.terms.contains(.hasWork), kept * 2 < before {
                    steps.loss = Loss(kept: kept, before: before)
                }
                reached = now
                before = kept
            }
            return steps
        }

        /// The terms that a tap can add or remove, each with its albums. Typed text gives "contains" and "does not
        /// contain" first. Then come the terms in use, then the term with the most albums. A free term that leaves no
        /// album is not here. `joining` is the condition that the next term joins with "or".
        func choices(in scope: Scope, narrowing: String, of filter: ClassicalFilter, joining: Int?) -> [Choice] {
            let text = Term.genreContains(narrowing)
            var typed: [Term] = []
            var listed: [Term]
            switch scope {
            case .genres:
                if !text.key.isEmpty { typed = [text, .genreDoesNotContain(narrowing)] }
                listed = genres.map(Term.genre)
            case .tags:
                listed = [.hasWork, .hasMovement, .hasComposer]
            }
            if !text.key.isEmpty { listed = listed.filter { ClassicalFilter.folded($0.label).contains(text.key) } }

            let used = Set(filter.conditions.flatMap(\.terms))
            let kept = count(tags.map { filter.matches($0) })
            let free = counts(of: typed + listed, adding: joining, to: filter)
            func counted(_ terms: [Term]) -> [Choice] {
                terms.compactMap { term in
                    let count = used.contains(term) ? kept : free[term]
                    return count.map { Choice(term: term, count: $0) }
                }
            }
            let sorted = counted(listed).sorted { left, right in
                let leftUsed = used.contains(left.term)
                if leftUsed != used.contains(right.term) { return leftUsed }
                if left.count != right.count { return left.count > right.count }
                return left.term.label.localizedStandardCompare(right.term.label) == .orderedAscending
            }
            return counted(typed) + sorted
        }

        /// The albums that pass after each term joins the open condition, or starts a condition when none is open. A
        /// term is absent when it leaves no album, or when no track of the other conditions has it.
        ///
        /// A library can have hundreds of genres, so the albums are read once for all terms, not once for each term.
        private func counts(of terms: [Term], adding joining: Int?, to filter: ClassicalFilter) -> [Term: Int] {
            let open = joining.flatMap { filter.conditions.indices.contains($0) ? $0 : nil }
            var others = filter.conditions
            let widened = open.map { others.remove(at: $0) }
            // Finding a genre by its key spares a comparison of each genre with each combination of tags.
            var genrePositions: [String: Int] = [:]
            var otherPositions: [Int] = []
            for (position, term) in terms.enumerated() {
                if term.kind == .genre { genrePositions[term.key] = position } else { otherPositions.append(position) }
            }
            /// Whether the tags pass already, and the terms that let them pass when they do not.
            let states = tags.map { tags -> (passes: Bool, terms: [Int]) in
                guard others.allSatisfy({ $0.matches(tags) }) else { return (false, []) }
                let found =
                    tags.genres.compactMap { genrePositions[$0] } + otherPositions.filter { terms[$0].matches(tags) }
                return (widened?.matches(tags) == true, found)
            }
            var passing = 0
            var gained = terms.map { _ in 0 }
            for album in albums {
                var matching = 0
                var more: [Int: Int] = [:]
                for (tag, tracks) in album.tracks {
                    if states[tag].passes {
                        matching += tracks
                    } else {
                        for term in states[tag].terms { more[term, default: 0] += tracks }
                    }
                }
                if ClassicalFilter.counts(matching, of: album.trackCount) {
                    passing += 1
                } else {
                    for (term, tracks) in more where ClassicalFilter.counts(matching + tracks, of: album.trackCount) {
                        gained[term] += 1
                    }
                }
            }
            var counts: [Term: Int] = [:]
            for position in Set(states.flatMap(\.terms)) where passing + gained[position] > 0 {
                counts[terms[position]] = passing + gained[position]
            }
            return counts
        }

        /// The albums that count when these tags pass.
        private func count(_ passing: [Bool]) -> Int {
            albums.count(where: { album in
                let matching = album.tracks.reduce(0) { passing[$1.key] ? $0 + $1.value : $0 }
                return ClassicalFilter.counts(matching, of: album.trackCount)
            })
        }
    }
}
