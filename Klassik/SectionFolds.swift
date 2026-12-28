import Foundation

/// The result sections that the user folded away. A section is folded by its key, so a new search keeps the choice;
/// the set lives as long as the page that holds it.
struct SectionFolds: Equatable {
    private var folded: Set<String> = []

    func isFolded(_ section: String) -> Bool { folded.contains(section) }

    mutating func toggle(_ section: String) {
        if !folded.insert(section).inserted { folded.remove(section) }
    }

    mutating func open(_ section: String) { folded.remove(section) }

    /// The rows between the sentence and the heading of a section. A folded section has none.
    func rows(above section: String, in sections: [SectionRows]) -> Int {
        sections.prefix { $0.key != section }.filter { !isFolded($0.key) }.reduce(0) { $0 + $1.count }
    }
}

/// The rows that a section has while it is open, in the order of the page.
struct SectionRows: Equatable {
    var key: String
    var count: Int
}
