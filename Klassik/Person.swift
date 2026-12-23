/// One person of the library: a composer tag or a performer tag. One name can be both, and each kind keeps its own
/// match, so a tag alone does not name a person.
struct Person: Hashable, Sendable {
    enum Kind: String, Sendable { case composer, performer }
    var kind: Kind
    var tag: String

    static func composer(_ tag: String) -> Person { Person(kind: .composer, tag: tag) }
    static func performer(_ tag: String) -> Person { Person(kind: .performer, tag: tag) }

    /// The key of the person in the saved state of the background pass, such as "composer:Bach" (ADR 0042).
    var key: String { "\(kind.rawValue):\(tag)" }
}

extension Person {
    /// The person of a key that `key` made. Nil for any other text.
    init?(key: String) {
        guard let colon = key.firstIndex(of: ":"), let kind = Kind(rawValue: String(key[..<colon])) else { return nil }
        self.init(kind: kind, tag: String(key[key.index(after: colon)...]))
    }
}
