import Foundation

/// A term that a condition can hold: one value of a search or of the classical filter.
protocol ConditionTerm: Hashable, Sendable {
    /// The name as a chip shows it.
    var label: String { get }
}

/// One row of a search or of the classical filter. Its terms join with "or"; the conditions join with "and".
struct Condition<Term: ConditionTerm>: Hashable, Sendable {
    var terms: [Term]
}

/// The edits that the chip paragraph and the term list make. `joining` is the condition that the next term joins with
/// "or".
extension Array {
    /// A term in use goes. A free term joins the open condition with "or", else it starts a condition with "and".
    mutating func toggle<Term>(_ term: Term, joining: inout Int?) where Element == Condition<Term> {
        if contains(where: { $0.terms.contains(term) }) { return remove(term, joining: &joining) }
        if let open = joining, indices.contains(open) {
            self[open].terms.append(term)
        } else {
            append(Condition(terms: [term]))
            joining = nil
        }
    }

    /// Removes a term where it stands first. A term that no condition holds changes nothing.
    mutating func remove<Term>(_ term: Term, joining: inout Int?) where Element == Condition<Term> {
        for (position, condition) in enumerated() {
            guard let place = condition.terms.firstIndex(of: term) else { continue }
            return remove(term: place, of: position, joining: &joining)
        }
    }

    /// A condition that loses its last term goes too, and `joining` stays on its own condition.
    mutating func remove<Term>(term: Int, of position: Int, joining: inout Int?) where Element == Condition<Term> {
        guard indices.contains(position), self[position].terms.indices.contains(term) else { return }
        self[position].terms.remove(at: term)
        guard self[position].terms.isEmpty else { return }
        remove(at: position)
        if joining == position {
            joining = nil
        } else if let open = joining, open > position {
            joining = open - 1
        }
    }
}
