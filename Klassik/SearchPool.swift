import Foundation

extension Search {
    /// Rows with their recordings. The filter index builds one table for the results of Search, so a tap on a filter
    /// only says which of its rows a page shows. Every recording is a position in that index.
    final class RowTable: Sendable {
        /// The identity of the `WorkIndex` that the positions count in.
        let index: UUID
        /// The recordings of each row.
        let positions: [[Int]]
        /// The rows of each recording.
        let rowsOf: [[Int]]
        /// The performer of each row that stands for one: a role condition asks what that person did.
        let people: [String?]
        /// The row that each row counts as. A composer who also performs has two rows, as on Composers and on
        /// Performers, and is one result: the performer row counts as the composer row.
        let results: [Int]

        /// `recordings` is the number of recordings of the filter index.
        init(index: UUID, positions: [[Int]], people: [String?], results: [Int]? = nil, recordings: Int) {
            var rowsOf = [[Int]](repeating: [], count: recordings)
            for (row, positions) in positions.enumerated() {
                for position in positions { rowsOf[position].append(row) }
            }
            self.index = index
            self.positions = positions
            self.rowsOf = rowsOf
            self.people = people
            self.results = results ?? Array(positions.indices)
        }
    }

    /// The row of each result in one table: the works, then the people, then the albums. A person who composes has the
    /// composer row. Nil stands for a result that the index lost.
    struct Places: Sendable {
        let table: RowTable
        let rows: [Int?]
    }

    /// The result rows of a page, each with its recordings. A row stays when one of its recordings passes; the
    /// sheet counts rows, not recordings.
    struct Pool: Sendable {
        let table: RowTable
        /// Whether the page shows each row. Nil shows every row.
        var shown: [Bool]?
        /// The state of each row, or empty for a page without item terms.
        var states: [ItemState] = []

        init() { table = RowTable(index: UUID(), positions: [], people: [], recordings: 0) }

        init(table: RowTable, states: [ItemState] = []) {
            self.table = table
            self.states = states
        }

        func shows(_ row: Int) -> Bool { shown?[row] ?? true }
    }
}
