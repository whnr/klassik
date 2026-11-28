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

    static func scores(_ people: [String: Measures]) -> [String: Double] {
        let complete = people.filter {
            guard let sites = $0.value.sitelinks, let views = $0.value.pageViews else { return false }
            return sites >= 0 && views >= 0
        }
        let sites = median(people.values.compactMap(\.sitelinks).filter { $0 >= 0 })
        let views = median(people.values.compactMap(\.pageViews).filter { $0 >= 0 })
        return complete.mapValues {
            0.6 * sqrt(Double($0.sitelinks ?? 0) / sites) + 0.4 * sqrt(Double($0.pageViews ?? 0) / views)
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
