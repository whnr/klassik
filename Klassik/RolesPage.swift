import Foundation

/// The lines of the Roles page, as values.js and library.js `values` draw them: the roles that the app words, A to Z
/// in the app language, then the tagged subRoles A to Z, indented under Performers. A line counts the people of the
/// page that it opens, so the count always equals that page's count, and a line that counts nobody hides.
enum RolesPage {
    struct Line {
        var line: PageLine
        /// The recordings that the line stands for. The filter sheet counts lines by them.
        var recordings: [String]
    }

    /// The lines that the conditions leave. A role line opens Performers with its role as the first condition.
    static func lines(index: WorkIndex, conditions: [Search.Condition], filters: SearchFilters?) -> [Line] {
        let filters = conditions.isEmpty ? nil : filters ?? SearchFilters(index: index)
        let passing = filters?.recordings(matching: conditions)
        let composers = ListPage.people(of: .composers, in: index).filter { composer in
            passing.map { ids in composer.recordings.contains { ids.contains($0.id) } } ?? true
        }
        // Each performer counts once for each role that they hold on a recording that passes.
        var performers: [ListPage.Person] = []
        var holders: [String: Int] = [:]
        for performer in ListPage.people(of: .performers, in: index) {
            var roles = Set<String>()
            var kept = false
            for recording in performer.recordings
            where filters?.passes(conditions, person: performer.name, recordings: [recording.id]) ?? true {
                kept = true
                roles.formUnion(index.roleTags.roles(of: performer.name, on: recording.id))
            }
            if kept { performers.append(performer) }
            for role in roles { holders[role, default: 0] += 1 }
        }

        func line(_ name: String, _ count: Int, to page: Page, recordings: [String], indented: Bool = false) -> Line {
            var line = PageLine.value(name, count: .people(count), destination: .role(page))
            line.isIndented = indented
            return Line(line: line, recordings: recordings)
        }
        func filtered(by role: String) -> Page {
            let condition = Search.Condition(terms: [Search.Term(scope: .roles, name: role)])
            return .performers(ListPageStart(conditions: [condition] + conditions))
        }
        var heads: [(head: Line, subs: [Line])] = []
        if !composers.isEmpty {
            let page = Page.composers(ListPageStart(conditions: conditions))
            let recordings = composers.flatMap { $0.recordings.map(\.id) }
            heads.append((line(L("Composers"), composers.count, to: page, recordings: recordings), []))
        }
        let worded = ["arranger": L("Arrangers"), "conductor": L("Conductors"), "lyricist": L("Lyricists")]
        for (role, word) in worded {
            guard let count = holders[role] else { continue }
            let recordings = index.roleTags.recordings(holding: role)
            heads.append((line(word, count, to: filtered(by: role), recordings: recordings), []))
        }
        if !performers.isEmpty {
            let subs = holders.compactMap { role, count -> Line? in
                guard !RoleTags.mainRoles.contains(role), let name = index.roleTags.spelling[role] else { return nil }
                let recordings = index.roleTags.recordings(holding: role)
                return line(name, count, to: filtered(by: name), recordings: recordings, indented: true)
            }
            let page = Page.performers(ListPageStart(conditions: conditions))
            let recordings = Array(Set(performers.flatMap { $0.recordings.map(\.id) }))
            heads.append((line(L("Performers"), performers.count, to: page, recordings: recordings), subs))
        }
        let byName = { (a: Line, b: Line) in a.line.name.localizedStandardCompare(b.line.name) == .orderedAscending }
        return heads.sorted { byName($0.head, $1.head) }.flatMap { [$0.head] + $0.subs.sorted(by: byName) }
    }
}
