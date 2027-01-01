import Foundation

extension Enrichment {
    /// Reads the composer ID, then one page for each turn.
    private func readList(of composer: String, raw: MusicBrainz.WorkCache) async throws {
        let generation = generation
        guard let id = cache.composerIDs[composer] else {
            guard composer != Song.unknownComposer, !cache.unknownComposers.contains(composer) else {
                queue.skipList(of: composer)
                return
            }
            let id = try await musicBrainz.composerID(named: composer)
            try check(generation)
            if let id {
                cache.composerIDs[composer] = id
            } else {
                cache.unknownComposers.insert(composer)
            }
            return
        }
        let page = try await musicBrainz.works(composerID: id, offset: queue.offset(of: composer))
        try check(generation)
        queue.add(page, to: composer)
        await raw.add(queue.list(of: composer).known)
    }

    /// The composer ID that a settled work gives.
    private func knownComposerID(_ name: String, in index: WorkIndex) -> String? {
        if let id = cache.composerIDs[name] { return id }
        let works = index.composer(named: name)?.works ?? []
        guard let id = works.lazy.compactMap({ self.facts(of: $0)?.composerID }).first else { return nil }
        cache.composerIDs[name] = id
        return id
    }

    /// One step for one work: a search for its ID, or its facts by the ID.
    func ask(
        for work: WorkIndex.Work, in list: WorkQueue.List, raw: MusicBrainz.WorkCache? = nil
    ) async throws {
        let generation = generation
        let known = list.known
        if let id = cache.musicBrainzID(of: work) {
            guard cache.works[id] == nil, !cache.unknownIDs.contains(id) else { return }
            let answer = try await musicBrainz.work(id: id, known: known, raw: raw)
            try check(generation)
            if var facts = answer {
                if facts.composed == nil,
                    let known = cache.works.values.first(where: { $0.id == facts.id && $0.composed != nil })
                {
                    facts.composed = known.composed
                    facts.source = known.source
                }
                cache.works[id] = facts
                // The first composer relation can name another person, so a later work does not change the ID.
                if cache.composerIDs[work.composer] == nil { cache.composerIDs[work.composer] = facts.composerID }
            } else {
                cache.unknownIDs.insert(id)
            }
            return
        }
        var found: [WorkCandidate] = []
        var byCatalogue = true
        if let composerID = cache.composerIDs[work.composer], !known.isEmpty {
            (found, byCatalogue) = MusicBrainz.candidates(
                in: Array(known.values), composerID: composerID, title: work.title)
        }
        // A whole list needs no search.
        if found.isEmpty, !list.isWhole, let catalogue = CatalogueNumber.find(in: work.title) {
            found = try await musicBrainz.candidates(composer: work.composer, catalogue: catalogue)
            byCatalogue = true
        }
        try check(generation)
        // A restore can bring the listener's decision while the search runs. The decision wins.
        guard !cache.rejected.contains(work.id) else { return }
        guard cache.links[work.id] == nil else { return }
        // Two works with the same words but no shared catalogue number are two works, not two spellings.
        let best = byCatalogue ? MusicBrainz.confident(found, for: work.title) : (found.count == 1 ? found.first : nil)
        if let best {
            cache.links[work.id] = best.id
        } else if found.isEmpty {
            cache.unmatched.insert(work.id)
        } else {
            cache.candidates[work.id] = Array(found.prefix(5))
        }
    }

    /// What the pass does in one turn. A turn sends the requests of one work or of one page, so that a work that the
    /// listener opens waits for one turn only.
    private enum Turn {
        /// The composer ID or the next page of the composer's list.
        case list
        case work(WorkIndex.Work)
        /// The list failed, and nothing else can match the work.
        case later
    }

    func enrichWorks(_ index: WorkIndex, updates: AsyncStream<DateUpdate>.Continuation) async throws {
        queue.start(index, failedPasses: failuresInARow) { cache.needsLookUp($0) }
        let raw = MusicBrainz.WorkCache()
        var failure: (any Error)?
        while let next = queue.next(where: { cache.needsLookUp($0) }) {
            // Works that a list settles send nothing. The screen gets its turn between them.
            await Task.yield()
            try Task.checkCancellation()
            guard isConnectionGood() else {
                musicBrainzFailed = true
                worksNeedConnection = true
                failure = URLError(.notConnectedToInternet)
                break
            }
            if activeSource != .musicBrainz { activeSource = .musicBrainz }
            let turn = self.turn(for: next, in: index)
            let sent = musicBrainzRequests
            do {
                switch turn {
                case .list: try await readList(of: next.composer, raw: raw)
                case .work(let work):
                    try await lookUp(work, raw: raw)
                    if let facts = facts(of: work), cache.isUndated(facts),
                        dates.open(in: cache).count >= Wikidata.batchSize
                    {
                        updates.yield(.full)
                    }
                case .later: queue.putOff(next)
                }
                try Task.checkCancellation()
                if musicBrainzRequests > sent {
                    worksNeedConnection = false
                    queue.answered()
                    musicBrainzFailed = false
                }
            } catch {
                try Task.checkCancellation()
                musicBrainzFailed = true
                worksNeedConnection = Web.isConnectionFailure(error)
                failure = error
                guard goesOn(after: turn, of: next) else { break }
            }
            publish()
        }
        try Task.checkCancellation()
        recount()
        if let count, count.done == count.total {
            musicBrainzFailed = false
            failure = nil
        } else if failure != nil {
            musicBrainzFailed = true
        }
        activeSource = nil
        updates.yield(.flush)
        if let failure { throw failure }
    }

    private func turn(for work: WorkIndex.Work, in index: WorkIndex) -> Turn {
        let composer = work.composer
        let needsList = cache.onlyListMatches(work)
        let composerID = knownComposerID(composer, in: index)
        // A tagged work names its composer. A work that the listener wants does not wait for a list.
        let goesAlone =
            queue.isLastRound || queue.isUrgent(work) || (composerID == nil && cache.musicBrainzID(of: work) != nil)
        let cache = cache
        if needsList || !goesAlone,
            queue.wantsList(
                of: composer, needsIt: { cache.onlyListMatches($0) },
                searchCost: {
                    guard cache.needsLookUp($0) else { return 0 }
                    return cache.musicBrainzID(of: $0) == nil && !cache.onlyListMatches($0) ? 2 : 1
                })
        {
            if composerID != nil { return .list }
            // A name can be ambiguous, so the tagged works go before the name search (ADR 0011).
            let isTagged = { (other: WorkIndex.Work) in
                self.cache.musicBrainzID(of: other) != nil && self.cache.needsLookUp(other)
            }
            if let tagged = queue.first(of: composer, where: isTagged) { return .work(tagged) }
            guard index.composer(named: composer)?.works.contains(where: isTagged) == true else { return .list }
            // A tagged work failed, so the composer is not known yet.
            queue.failList(of: composer)
        }
        return needsList && queue.list(of: composer).isFailed ? .later : .work(work)
    }

    /// Notes the failure of a turn. Returns false when the pass must end.
    private func goesOn(after turn: Turn, of next: WorkIndex.Work) -> Bool {
        switch turn {
        case .list:
            queue.failList(of: next.composer)
            return queue.fail(cache.onlyListMatches(next) ? next : nil)
        case .work(let work): return queue.fail(work)
        case .later: return true
        }
    }

    private func lookUp(_ work: WorkIndex.Work, raw: MusicBrainz.WorkCache) async throws {
        try await ask(for: work, in: queue.list(of: work.composer), raw: raw)
    }
}
