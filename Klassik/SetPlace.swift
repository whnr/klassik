import Foundation

/// The place of a work in its set: opus and number, then the number of the title, then the date, then the title.
/// A work without one of them follows the works that have it.
///
/// A thematic catalogue gives no place. It can group by key: RV 315, "Summer", comes after RV 297, "Winter".
struct SetPlace: Sendable {
    /// "8 no. 2". The tag comes first; MusicBrainz fills the gap.
    private let opus: String?
    /// 14 in "Waltz No. 14". It comes before the date, because a series can have a later number for an older work.
    private let number: Int?
    private let composed: YearSpan?
    private let title: String
    private let id: String

    init(_ work: WorkIndex.Work, facts: WorkFacts?) {
        let opus = CatalogueNumber.opus(in: work.title) ?? facts.flatMap { CatalogueNumber.opus(in: $0.title) }
        // "Op. 1/2" and "Op. 1 No. 2" are the same place.
        self.opus = opus?.number.replacingOccurrences(of: "/", with: " no. ")
        number = work.title.firstMatch(of: /\b[Nn][or]\.?\s*([0-9]+)/).flatMap { Int($0.1) }
        composed = facts?.composed
        title = work.title
        id = work.id
    }

    func isBefore(_ other: SetPlace) -> Bool {
        let orders = [
            Self.order(opus, other.opus) { $0.localizedStandardCompare($1) },
            Self.order(number, other.number),
            Self.order(composed?.start, other.composed?.start),
            Self.order(composed?.end, other.composed?.end),
            title.localizedStandardCompare(other.title),
            // Two works can share a title. Their IDs keep the order the same after each start.
            Self.order(id, other.id),
        ]
        return orders.first { $0 != .orderedSame } == .orderedAscending
    }

    private static func order<Value: Comparable>(_ a: Value?, _ b: Value?) -> ComparisonResult {
        order(a, b) { $0 == $1 ? .orderedSame : $0 < $1 ? .orderedAscending : .orderedDescending }
    }

    private static func order<Value>(
        _ a: Value?, _ b: Value?, by compare: (Value, Value) -> ComparisonResult
    ) -> ComparisonResult {
        switch (a, b) {
        case (let a?, let b?): compare(a, b)
        case (_?, nil): .orderedAscending
        case (nil, _?): .orderedDescending
        case (nil, nil): .orderedSame
        }
    }
}
