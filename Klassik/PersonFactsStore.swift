import Foundation
import Observation

/// How a tag turns into a Wikidata person.
enum PersonResolution: Codable, Equatable, Sendable {
    /// The Wikidata item of the person.
    case person(String)
    /// The works do not decide: the listener picks. Only a composer tag gets a pick list.
    case pick([PersonMatch])
    /// One surname tag holds works of several composers, here with their names. Only a composer tag is mixed.
    case mixed([String])
    /// Wikidata knows nobody, or the listener picked "None of these".
    case unknown
}

/// The person facts of the device, cached by Wikidata item and by composer tag.
/// Missing facts stay open for another lookup on the next visit.
@MainActor @Observable
final class PersonFactsStore {
    struct PictureWork: Codable, Equatable, Sendable {
        var portrait: PersonPortrait
        var old: PersonPortrait?
    }

    struct Cache: Codable, Sendable {
        /// Facts need a new version when parsing rules require another lookup.
        static let version = 3
        var version = Cache.version
        var people: [String: PersonFacts] = [:]
        /// The resolution of each composer tag.
        var composers: [String: PersonResolution] = [:]
        /// The Wikidata item of each MusicBrainz artist ID. An empty text means that Wikidata has none.
        var artists: [String: String] = [:]
        /// The tags that the listener decided by hand. No lookup changes them.
        var chosen: Set<String> = []
        /// Answers to a pick list while the works had no MusicBrainz IDs. A lookup can still replace them. A backup
        /// carries them, because the listener decided.
        var openChoices: Set<String> = []
        /// Explicit pickers must survive launch even when the works have no MusicBrainz IDs.
        var reopenedPickers: Set<String> = []
        /// The MusicBrainz artist IDs that each resolution used, so that a lookup runs again only for new IDs.
        var inputs: [String: [String]] = [:]
        /// The resolution of each performer tag: a person or unknown.
        var performers: [String: PersonResolution] = [:]
        /// Manual performer choices, including no match, must survive the background pass.
        var chosenPerformers: Set<String> = []
        /// When the background pass last settled each person: "composer:<tag>" or "performer:<tag>".
        var checked: [String: Date] = [:]
        /// When each check of the background pass falls due, with its random spread.
        var due: [String: Date] = [:]
        var picturePending: [String: PictureWork] = [:]
        /// When the background pass asks Commons again for an unread picture, by person key.
        var pictureWait: [String: Date] = [:]
        /// How many passes in a row ended without the picture, by person key. It sets the length of the wait.
        var pictureFailures: [String: Int] = [:]

        init() {}

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 0
            people = try container.decode([String: PersonFacts].self, forKey: .people)
            composers = try container.decode([String: PersonResolution].self, forKey: .composers)
            artists = try container.decode([String: String].self, forKey: .artists)
            chosen = try container.decode(Set<String>.self, forKey: .chosen)
            openChoices = try container.decodeIfPresent(Set<String>.self, forKey: .openChoices) ?? []
            reopenedPickers = try container.decodeIfPresent(Set<String>.self, forKey: .reopenedPickers) ?? []
            inputs = try container.decode([String: [String]].self, forKey: .inputs)
            // Performer mappings are optional for caches that hold composers only. Older builds saved each
            // performer as a Wikidata item, with an empty text for nobody. A failed read of the resolutions is
            // harmless: it means that older form, which the next read takes.
            if let resolutions = try? container.decodeIfPresent([String: PersonResolution].self, forKey: .performers) {
                performers = resolutions
            } else {
                performers =
                    try container.decodeIfPresent([String: String].self, forKey: .performers)?
                    .mapValues { $0.isEmpty ? PersonResolution.unknown : .person($0) } ?? [:]
            }
            chosenPerformers = try container.decodeIfPresent(Set<String>.self, forKey: .chosenPerformers) ?? []
            checked = try container.decodeIfPresent([String: Date].self, forKey: .checked) ?? [:]
            due = try container.decodeIfPresent([String: Date].self, forKey: .due) ?? [:]
            picturePending = try container.decodeIfPresent([String: PictureWork].self, forKey: .picturePending) ?? [:]
            pictureWait = try container.decodeIfPresent([String: Date].self, forKey: .pictureWait) ?? [:]
            pictureFailures = try container.decodeIfPresent([String: Int].self, forKey: .pictureFailures) ?? [:]
            // A saved pick list that the name rule settles takes its composer, without a request. The facts
            // load on the next lookup, and the background pass takes the tag first.
            for (tag, resolution) in composers where !chosen.contains(tag) && !reopenedPickers.contains(tag) {
                guard case .pick(let found) = resolution,
                    case .person(let qid) = PersonFactsStore.settle(tag, found: found)
                else { continue }
                composers[tag] = .person(qid)
                checked[Person.composer(tag).key] = nil
                due[Person.composer(tag).key] = nil
            }
            // Resolutions and listener choices must survive facts invalidation.
            if version < 1 { people = [:] }
            // Older builds saved facts without a picture when the Commons request failed. A person without a
            // picture gets one more check, which keeps the facts and asks Commons again.
            if version < 2 {
                for (qid, facts) in people where facts.portrait == nil { people[qid]?.pictureUnread = true }
            }
            // Best known needs one background refresh of matched facts from caches without its measures.
            if version < 3 {
                let groups: [(Person.Kind, [String: PersonResolution])] = [
                    (.composer, composers), (.performer, performers),
                ]
                for (kind, resolutions) in groups {
                    for (tag, resolution) in resolutions {
                        guard case .person(let qid) = resolution, people[qid]?.sitelinkCount == nil else { continue }
                        due[Person(kind: kind, tag: tag).key] = .distantPast
                    }
                }
            }
            version = Cache.version
        }
    }

    private(set) var cache = Cache()
    private(set) var lastError: String?
    /// The tags that a lookup runs for.
    private(set) var loading: Set<String> = []

    /// Work articles go out through the same service, so they share its pace, its languages and its end.
    private(set) var service: PersonFactsService
    private var retired = false
    private let file: JSONFileWriter

    init(
        service: PersonFactsService = PersonFactsService(),
        cacheURL: URL = .applicationSupportDirectory.appending(path: "person-facts.json")
    ) {
        self.service = service
        file = JSONFileWriter(cacheURL)
        // A file that does not read starts empty, and the lookups fill it again.
        cache = (try? JSONFile.read(Cache.self, from: cacheURL)) ?? Cache()
        let fetch = service.fetch
        self.service.fetch = { [weak self] request in
            guard let self, await self.retired == false else { throw CancellationError() }
            return try await fetch(request)
        }
    }

    /// The folder of the saved facts.
    var folder: URL { file.url.deletingLastPathComponent() }

    // MARK: Reading

    /// Whether a library was here: only the lookups of a library and the choices of its listener add a composer.
    var hasComposers: Bool { !cache.composers.isEmpty }

    func bestKnown(in index: WorkIndex) -> BestKnown.People {
        func measures(_ facts: PersonFacts?) -> BestKnown.Measures {
            .init(sitelinks: facts?.sitelinkCount, pageViews: facts?.pageViews)
        }
        return BestKnown.People(
            composers: Dictionary(
                uniqueKeysWithValues: index.composers.map {
                    ($0.name, measures(facts(of: .composer($0.name))))
                }),
            performers: Dictionary(
                uniqueKeysWithValues: index.performers.map {
                    ($0.name, measures(facts(of: .performer($0.name))))
                }))
    }

    /// What the lookup found for the person. Nil before the first lookup ends.
    func resolution(of person: Person) -> PersonResolution? {
        cache[keyPath: Self.resolutions(person.kind)][person.tag]
    }

    /// The Wikidata item that the person stands for now, if it has one.
    func qid(of person: Person) -> String? {
        if case .person(let qid)? = resolution(of: person) { return qid }
        return nil
    }

    /// The facts of the person. Nil when Wikidata knows nobody, or not yet.
    func facts(of person: Person) -> PersonFacts? {
        qid(of: person).flatMap { cache.people[$0] }
    }

    /// True when the saved facts of the item hold texts of other languages than the app asks for now.
    func hasStaleTexts(_ qid: String) -> Bool {
        cache.people[qid]?.needsTexts(for: service.textLanguages()) ?? false
    }

    /// True when a lookup for the person has finished, with or without a match.
    func hasResolved(_ person: Person) -> Bool {
        guard let resolution = resolution(of: person) else { return false }
        guard case .person(let qid) = resolution else { return true }
        return cache.people[qid] != nil
    }

    // MARK: Lookup

    /// Finds the person of a tag, for a page. `artistIDs` are the MusicBrainz composer IDs of the works under a
    /// composer tag: when they all lead to one Wikidata person, the works decide. A performer has none.
    /// The result is false for a failed request only: a tag that needs no lookup counts as done.
    @discardableResult
    func resolve(_ person: Person, artistIDs: [String] = []) async -> Bool {
        switch person.kind {
        case .composer: return await resolve(composer: person.tag, artistIDs: artistIDs)
        case .performer: return await resolve(performer: person.tag)
        }
    }

    /// A failed lookup leaves nothing in the cache, so the next visit asks again.
    private func resolve(performer tag: String) async -> Bool {
        guard !loading.contains(tag) else { return true }
        if hasResolved(.performer(tag)) {
            // The old texts stay on the page until the new ones arrive.
            guard let qid = qid(of: .performer(tag)), hasStaleTexts(qid) else { return true }
            return await refresh(qid)
        }
        loading.insert(tag)
        defer { loading.remove(tag) }
        do {
            if cache.chosenPerformers.contains(tag), let qid = qid(of: .performer(tag)) {
                // A restored choice comes without facts. A missing item must not replace the choice.
                _ = try await load(qid)
            } else if let qid = try await service.performer(named: tag)?.qid {
                // The item is saved only with its facts, as for a composer.
                let loaded = try await load(qid)
                guard !cache.chosenPerformers.contains(tag) else { return true }
                cache.performers[tag] = loaded ? .person(qid) : .unknown
            } else {
                guard !cache.chosenPerformers.contains(tag) else { return true }
                cache.performers[tag] = .unknown
            }
            lastError = nil
            save()
            return true
        } catch {
            if !Task.isCancelled { lastError = Web.lookupErrorText(error) }
            save()
            return false
        }
    }

    private func resolve(composer tag: String, artistIDs: [String]) async -> Bool {
        let inputs = Set(artistIDs).sorted()
        let chosen = cache.chosen.contains(tag)
        guard !loading.contains(tag), tag != Song.unknownComposer,
            chosen ? lacksFacts(tag) : cache.composers[tag] == nil || cache.inputs[tag] != inputs || lacksFacts(tag)
        else { return true }
        loading.insert(tag)
        defer { loading.remove(tag) }
        do {
            if chosen, case .person(let qid)? = cache.composers[tag] {
                // A missing item or failed request must not replace the listener's choice.
                _ = try await load(qid)
            } else {
                var resolution = try await decide(tag, artistIDs: inputs)
                // The resolution is saved only with its facts: a failed load leaves the tag open for the next visit.
                if case .person(let qid) = resolution, try await load(qid) == false { resolution = .unknown }
                guard !cache.chosen.contains(tag) else { return true }
                cache.composers[tag] = resolution
                cache.openChoices.remove(tag)
                cache.reopenedPickers.remove(tag)
                cache.inputs[tag] = inputs
            }
            lastError = nil
            save()
            return true
        } catch {
            if !Task.isCancelled { lastError = Web.lookupErrorText(error) }
            save()
            return false
        }
    }

    // MARK: Background pass

    /// The seconds until Wikimedia lets the next person request go, after a throttle, or 0.
    func throttleHold() async -> Double {
        await service.pacer.hold
    }

    /// Loads the facts of an item again. The old facts stay when the request fails or the item is gone.
    /// Returns false on a failed request.
    func refresh(_ qid: String) async -> Bool {
        do {
            if var facts = try await service.facts(qid: qid) {
                // A stored picture stays until Commons answers for its replacement (ADR 0059).
                if facts.pictureUnread == true, let old = cache.people[qid], let portrait = old.portrait {
                    facts.portrait = portrait
                    facts.credits += old.credits.filter { $0.kind == .picture }
                }
                if let old = cache.people[qid] { facts.keepTexts(of: old, wanted: service.textLanguages().wanted) }
                // Views of an older month sort the person better than no views until the retry answers.
                if facts.pageViewsUnread == true, facts.pageViews == nil {
                    facts.pageViews = cache.people[qid]?.pageViews
                }
                cache.people[qid] = facts
            } else {
                // The item answered without facts: there is no picture to read.
                cache.people[qid]?.pictureUnread = nil
                cache.people[qid]?.pictureFile = nil
            }
            lastError = nil
            save()
            return true
        } catch {
            if !Task.isCancelled { lastError = Web.lookupErrorText(error) }
            return false
        }
    }

    /// Asks Commons again for the unread picture of an item. Facts without the file name load again in full.
    /// Returns false on a failed request.
    func retryPicture(_ qid: String) async -> Bool {
        guard var facts = cache.people[qid], let file = facts.pictureFile else { return await refresh(qid) }
        do {
            let found = try await service.portrait(file: file)
            facts.portrait = found?.portrait
            facts.credits.removeAll { $0.kind == .picture }
            if let found { facts.credits.append(found.credit) }
            facts.pictureUnread = nil
            facts.pictureFile = nil
            cache.people[qid] = facts
            lastError = nil
            save()
            return true
        } catch {
            if !Task.isCancelled { lastError = Web.lookupErrorText(error) }
            return false
        }
    }

    /// Finds the person of a tag by the tag alone, for the background pass (ADR 0042). It uses no MusicBrainz
    /// ID. A tag with a resolution keeps it, unless `again` asks Wikidata again. The listener's choice stays.
    /// Returns false on a failed request.
    @discardableResult
    func lookUp(_ person: Person, again: Bool = false) async -> Bool {
        let tag = person.tag
        switch person.kind {
        case .composer:
            if !again, case .person(let qid)? = cache.composers[tag] {
                return cache.people[qid] != nil && !hasStaleTexts(qid) ? true : await refresh(qid)
            }
            guard again || cache.composers[tag] == nil, !cache.chosen.contains(tag) else { return true }
            // `resolve` asks again only when the saved inputs differ from the new ones.
            cache.inputs[tag] = nil
            return await resolve(composer: tag, artistIDs: [])
        case .performer:
            if again, !cache.chosenPerformers.contains(tag) { cache.performers[tag] = nil }
            return await resolve(performer: tag)
        }
    }

    /// Marks each person whose texts have other languages than the app asks for as unchecked, so that the next pass
    /// loads their facts again. The old texts stay on the pages until the new ones arrive (`PersonFacts.keepTexts`).
    func invalidateTexts() {
        var changed = false
        for key in Array(cache.checked.keys) {
            guard let person = Person(key: key), let qid = qid(of: person), hasStaleTexts(qid) else { continue }
            cache.checked[key] = nil
            cache.due[key] = nil
            changed = true
        }
        if changed { save() }
    }

    /// Records that the background pass settled a person, and when the person falls due again.
    func markChecked(_ key: String, at date: Date, due: Date) {
        cache.checked[key] = date
        cache.due[key] = due
        cache.pictureWait[key] = nil
        cache.pictureFailures[key] = nil
        save()
    }

    func queuePicture(_ key: String, portrait: PersonPortrait, old: PersonPortrait?) {
        cache.picturePending[key] = PictureWork(portrait: portrait, old: old)
        save()
    }

    func finishPicture(_ key: String, work: PictureWork) {
        guard cache.picturePending[key] == work else { return }
        cache.picturePending[key] = nil
        save()
    }

    func saved() async { await file.last?.value }

    /// Records when the background pass tries a failed person again. The person stays unchecked.
    func postpone(_ key: String, due: Date) {
        cache.due[key] = due
        save()
    }

    /// Records when the background pass asks again for a picture that Commons did not answer.
    func postponePicture(_ key: String, until date: Date, failures: Int) {
        cache.pictureWait[key] = date
        cache.pictureFailures[key] = failures
        save()
    }

    /// The live name search. Without an answer it runs again after each wait of `retries`, because the first search
    /// after a reconnect can fail. Without a network it runs once: the caller searches again when the network returns.
    /// Nil: no answer, so the sheet keeps the page's match only.
    func personMatches(
        named tag: String, on network: ServerConnection.Network, retries: [Duration] = AppModel.reconnectRetries
    ) async -> [PersonMatch]? {
        var found = await searchOnce(named: tag)
        guard network.satisfied else { return found }
        for wait in retries where found == nil {
            do { try await Task.sleep(for: wait) } catch { return nil }
            found = await searchOnce(named: tag)
        }
        return found
    }

    private func searchOnce(named tag: String) async -> [PersonMatch]? {
        do {
            let found = try await service.people(named: tag)
            lastError = nil
            return found
        } catch {
            if !Task.isCancelled { lastError = Web.lookupErrorText(error) }
            return nil
        }
    }

    /// The listener's choice from the page menu. Nil is "None of these". The name and description apply before
    /// the facts request. A failed request keeps the manual choice.
    func choose(_ match: PersonMatch?, for person: Person) {
        cache[keyPath: Self.choices(person.kind)].insert(person.tag)
        cache[keyPath: Self.resolutions(person.kind)][person.tag] = match.map { .person($0.qid) } ?? .unknown
        if person.kind == .composer { cache.reopenedPickers.remove(person.tag) }
        if let match, cache.people[match.qid] == nil {
            cache.people[match.qid] = PersonFacts(
                qid: match.qid, name: match.name, description: match.description, textKey: "")
        }
        save()
        if let match {
            Task { _ = await refresh(match.qid) }
        }
    }

    /// The listener's answer to the pick list of a composer tag. Nil is "None of these". Unlike a choice from the
    /// menu, it waits for the facts, and it stays open while the works have no MusicBrainz IDs (`pin`).
    func choose(_ match: PersonMatch?, inPickListOf tag: String) async {
        pin(tag)
        guard let match else {
            cache.composers[tag] = .unknown
            cache.reopenedPickers.remove(tag)
            save()
            return
        }
        loading.insert(tag)
        defer { loading.remove(tag) }
        do {
            cache.composers[tag] = try await load(match.qid) ? .person(match.qid) : .unknown
            cache.reopenedPickers.remove(tag)
            lastError = nil
        } catch {
            if !Task.isCancelled { lastError = Web.lookupErrorText(error) }
        }
        save()
    }

    /// Takes the decisions of a backup. A person without facts on the device gets them on the next visit or pass.
    func restore(_ decisions: [Backup.Decisions.PersonDecision], for kind: Person.Kind) {
        for decision in decisions {
            let person = Person(kind: kind, tag: decision.name)
            let resolution = PersonResolution(decision.wikidata)
            cache[keyPath: Self.choices(kind)].insert(person.tag)
            if kind == .composer { cache.reopenedPickers.remove(person.tag) }
            guard cache[keyPath: Self.resolutions(kind)][person.tag] != resolution else { continue }
            cache[keyPath: Self.resolutions(kind)][person.tag] = resolution
            // The check belongs to the replaced person. Without it, the pass takes this person as a new one.
            cache.checked[person.key] = nil
            cache.due[person.key] = nil
        }
        save()
    }

    /// Lets the listener choose again, from the composers that Wikidata finds for the tag.
    func chooseAgain(composer tag: String) async {
        loading.insert(tag)
        defer { loading.remove(tag) }
        do {
            let found = try await service.composers(named: tag)
            cache.composers[tag] = found.isEmpty ? .unknown : .pick(found)
            cache.reopenedPickers.insert(tag)
            pin(tag)
            lastError = nil
        } catch {
            if !Task.isCancelled { lastError = Web.lookupErrorText(error) }
        }
        save()
    }

    /// True when the facts of the item are on the device after the call. False: Wikidata has no such item.
    private func load(_ qid: String) async throws -> Bool {
        if cache.people[qid] != nil {
            if hasStaleTexts(qid) { _ = await refresh(qid) }
            return true
        }
        guard let facts = try await service.facts(qid: qid) else { return false }
        cache.people[qid] = facts
        return true
    }

    private func lacksFacts(_ tag: String) -> Bool {
        guard case .person(let qid)? = cache.composers[tag] else { return false }
        return cache.people[qid] == nil || hasStaleTexts(qid)
    }

    /// Keeps the listener's decision against later lookups. A decision made while the works had no
    /// MusicBrainz IDs yet stays open: the works may settle it when the IDs arrive.
    private func pin(_ tag: String) {
        if cache.inputs[tag]?.isEmpty == true {
            cache.openChoices.insert(tag)
        } else {
            cache.chosen.insert(tag)
        }
    }

    private static func resolutions(_ kind: Person.Kind) -> WritableKeyPath<Cache, [String: PersonResolution]> {
        switch kind {
        case .composer: \.composers
        case .performer: \.performers
        }
    }

    /// The tags whose resolution the listener decided by hand.
    private static func choices(_ kind: Person.Kind) -> WritableKeyPath<Cache, Set<String>> {
        switch kind {
        case .composer: \.chosen
        case .performer: \.chosenPerformers
        }
    }

    private func decide(_ tag: String, artistIDs: [String]) async throws -> PersonResolution {
        var persons: [String] = []
        for id in Set(artistIDs).sorted() {
            let qid = try await person(ofArtist: id)
            if !qid.isEmpty, !persons.contains(qid) { persons.append(qid) }
        }
        let surnameOnly = Self.isSurnameOnly(tag)
        if persons.count == 1 { return .person(persons[0]) }
        if persons.count > 1, surnameOnly {
            var names: [String] = []
            for qid in persons {
                _ = try await load(qid)
                names.append(cache.people[qid]?.name ?? qid)
            }
            // The names keep one order, whatever order the artist IDs have.
            return .mixed(names.sorted { Self.fold($0) < Self.fold($1) })
        }
        return try await service.composerResolution(named: tag)
    }

    /// The resolution of a tag from the composers that a name search found, when the works do not decide.
    /// Wikidata gives the composer occupation to many relatives and friends of a composer, so the occupation
    /// alone does not decide. A full-name tag takes the one hit with that name. Hits with another name never
    /// count. A namesake whose description names the tag is described through the composer.
    /// For example, "grandfather of composer Ludwig van Beethoven" describes a relative. The composer wins over that namesake.
    nonisolated static func settle(_ tag: String, found: [PersonMatch]) -> PersonResolution {
        if found.isEmpty { return .unknown }
        if isSurnameOnly(tag) { return .pick(found) }
        let name = fold(tag)
        let exact = found.filter { fold($0.name) == name }
        if exact.isEmpty { return found.count == 1 ? .person(found[0].qid) : .pick(found) }
        let own = exact.filter { !fold($0.description ?? "").contains(name) }
        let left = own.isEmpty ? exact : own
        return left.count == 1 ? .person(left[0].qid) : .pick(left)
    }

    private func person(ofArtist id: String) async throws -> String {
        if let known = cache.artists[id] { return known }
        let qid = try await service.person(musicBrainzArtist: id)?.qid ?? ""
        cache.artists[id] = qid
        return qid
    }

    /// A tag of one word, such as "Strauss", leaves the person open.
    nonisolated static func isSurnameOnly(_ tag: String) -> Bool {
        tag.split(whereSeparator: \.isWhitespace).count < 2
    }

    nonisolated static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func retire() async {
        retired = true
        await file.retire()
    }

    func clear() {
        cache = Cache()
        file.remove()
    }

    /// The file is a cache: after a failed write, the next lookup saves all of it again.
    private func save() { file.write(cache) }
}

extension PersonFactsStore {
    /// The store of a launch. UI tests may give it answers through `PersonLaunchStub`.
    static func forLaunch() -> PersonFactsStore {
        #if DEBUG
            if let fetch = PersonLaunchStub.fetch {
                let service = PersonFactsService(fetch: fetch, pacer: WikimediaPacer(interval: .zero))
                return PersonFactsStore(service: service)
            }
        #endif
        return PersonFactsStore()
    }
}
