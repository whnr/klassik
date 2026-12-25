import Foundation

/// The place of a work in its set: opus and number, then the number of the title, then the date, then the title.
/// A work without one of them follows the works that have it. In a numbered series, the number comes first.
///
/// A thematic catalogue gives no place. It can group by key: RV 315, "Summer", comes after RV 297, "Winter".
struct SetPlace: Sendable {
    let id: String
    /// "8 no. 2". The tag comes first; MusicBrainz fills the gap.
    private let opus: String?
    /// 14 in "Waltz No. 14". It comes before the date, because a series can have a later number for an older work.
    private let number: Int?
    private let composed: YearSpan?
    private let title: String
    /// The opus numbers of a series can fall, and some of its works can have none: Dvořák's Symphony No. 5 is
    /// Op. 76, and No. 6 is Op. 60.
    private var isInSeries = false

    /// The places of all works of one set. Pass the whole set: one work can decide that it is no series.
    static func places(of works: [WorkIndex.Work], facts: (WorkIndex.Work) -> WorkFacts?) -> [SetPlace] {
        var places = works.map { SetPlace($0, facts: facts($0)) }
        // Numbers that start again in each opus do not name a place in the set.
        let isSeries = Dictionary(grouping: places, by: \.number).allSatisfy { number, sharing in
            number != nil && Set(sharing.compactMap(\.opus)).count <= 1
        }
        for index in places.indices { places[index].isInSeries = isSeries }
        return places
    }

    private init(_ work: WorkIndex.Work, facts: WorkFacts?) {
        let tagged = Self.opus(in: work.title)
        let known = facts.flatMap { Self.opus(in: $0.title) }
        // A tag can name the opus only, and MusicBrainz the number in it too.
        let knownFillsTag = tagged.map { known?.hasPrefix($0 + " no. ") == true } ?? true
        opus = knownFillsTag ? known : tagged
        number = CatalogueNumber.seriesNumber(in: work.title)
        composed = facts?.composed
        title = work.title
        id = work.id
    }

    /// "Op. 1/2" and "Op. 1 No. 2" are the same place.
    private static func opus(in title: String) -> String? {
        CatalogueNumber.opus(in: title)?.number.replacingOccurrences(of: "/", with: " no. ")
    }

    func isBefore(_ other: SetPlace) -> Bool {
        let orders = [
            isInSeries ? Self.order(number, other.number) : .orderedSame,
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
