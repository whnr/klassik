import Foundation

/// Measures stay separate until each person kind supplies its own library medians.
enum BestKnown {
    struct Measures: Equatable, Sendable {
        var sitelinks: Int?
        var pageViews: Int?
    }

    struct People: Equatable, Sendable {
        var composers: [String: Measures] = [:]
        var performers: [String: Measures] = [:]
    }

    /// One missing measure counts as zero. A person without any measure gets no score.
    static func scores(_ people: [String: Measures]) -> [String: Double] {
        func known(_ value: Int?) -> Int? { value.flatMap { $0 >= 0 ? $0 : nil } }
        let sites = median(people.values.compactMap { known($0.sitelinks) })
        let views = median(people.values.compactMap { known($0.pageViews) })
        return people.compactMapValues {
            let (personSites, personViews) = (known($0.sitelinks), known($0.pageViews))
            guard personSites != nil || personViews != nil else { return nil }
            return 0.6 * sqrt(Double(personSites ?? 0) / sites) + 0.4 * sqrt(Double(personViews ?? 0) / views)
        }
    }

    private static func median(_ values: [Int]) -> Double {
        let values = values.sorted().map(Double.init)
        guard !values.isEmpty else { return 1 }
        let middle = values.count / 2
        let value = values.count.isMultiple(of: 2) ? (values[middle - 1] + values[middle]) / 2 : values[middle]
        // An all-zero measure contributes zero without dividing by zero.
        return value > 0 ? value : 1
    }
}
