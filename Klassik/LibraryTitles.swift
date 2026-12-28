import Foundation

/// The title of a row of the Library. Each natural title is one whole string of the catalog; no title is built from
/// words. A combination without a natural title uses the one format `Kind, qualifier`, whose order each language owns.
enum LibraryTitles {
    /// The title in `language`, or in the app language.
    static func title(of row: LibraryRowSetup, in language: AppLanguage? = nil) -> String {
        let parts = plan(of: row, in: language)
        guard let qualifier = parts.qualifier else { return parts.head }
        return Localization.shared.string("\(parts.head), \(qualifier)", in: language)
    }

    /// The name of the row kind. A sheet heading takes one short line at every text size; the settings below it
    /// name the filter and the sort.
    static func heading(of row: LibraryRowSetup, in language: AppLanguage? = nil) -> String {
        Localization.shared.string(row.kind.traits.title, in: language)
    }

    /// Whether the title already says the sort, so that the subtitle does not repeat it.
    static func namesSort(of row: LibraryRowSetup) -> Bool { plan(of: row, in: nil).namesSort }

    /// The sort in the middle of a line. Code never changes letter case, so it has its own text.
    static func sortWord(_ sort: LibrarySort, in language: AppLanguage? = nil) -> String {
        // swift-format-ignore: AlwaysUseLowerCamelCase
        let L = reader(language)
        return switch sort {
        case .random: L("random")
        case .best: L("best known")
        case .newest: L("newest first")
        case .heard: L("last heard first")
        case .az: L("A to Z")
        }
    }

    // MARK: Plan

    private struct Plan {
        var head: String
        /// The one slot of the fallback format: a term, "filtered" or a sort.
        var qualifier: String?
        var namesSort: Bool
    }

    private static func plan(of row: LibraryRowSetup, in language: AppLanguage?) -> Plan {
        // swift-format-ignore: AlwaysUseLowerCamelCase
        let L = reader(language)
        let traits = row.kind.traits
        let terms = row.conditions.flatMap { $0 }
        let named = !traits.sorts.isEmpty && row.sort != traits.startSort
        let favourite = terms.map(\.kind) == [.favourite] ? traits.favouriteTitle : nil
        let natural = favourite == nil && named ? traits.sorts.first(where: { $0.sort == row.sort })?.title : nil
        var plan = Plan(head: L(favourite ?? natural ?? traits.title), qualifier: nil, namesSort: natural != nil)
        if row.kind == .saved, !terms.isEmpty {
            let language = language ?? Localization.shared.language
            plan.qualifier = row.filterSummary(in: language)
        } else if let first = terms.first, favourite == nil {
            plan.qualifier = terms.count == 1 ? first.phrase(in: language) : L("filtered")
        } else if named, natural == nil {
            plan.qualifier = sortWord(row.sort, in: language)
            plan.namesSort = true
        }
        return plan
    }

    private static func reader(_ language: AppLanguage?) -> (String.LocalizationValue) -> String {
        { Localization.shared.string($0, in: language) }
    }
}
