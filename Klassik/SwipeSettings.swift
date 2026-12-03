import Foundation
import Observation

/// An action that a row can hold on a swipe.
enum SwipeAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case playNext
    case addToQueue
    case download
    case favourite = "reference"

    var id: Self { self }

    var title: String {
        switch self {
        case .playNext: L("Play Next")
        case .addToQueue: L("Add to Queue")
        case .download: L("Download")
        case .favourite: L("Favourite")
        }
    }
}

/// Which actions sit on which swipe edge of a row. Two actions fit on each edge.
@MainActor @Observable
final class SwipeSettings {
    static let defaultLeading: [SwipeAction] = [.download, .favourite]
    static let defaultTrailing: [SwipeAction] = [.addToQueue, .playNext]
    static let slots = 2

    /// The actions on the edge that opens by a swipe to the right, in order. A slot can stay empty.
    var leading: [SwipeAction?] {
        didSet { save(leading, key: Self.leadingKey) }
    }
    /// The actions on the edge that opens by a swipe to the left, in order.
    var trailing: [SwipeAction?] {
        didSet { save(trailing, key: Self.trailingKey) }
    }

    private let defaults: UserDefaults
    nonisolated static let leadingKey = "swipe.leading"
    nonisolated static let trailingKey = "swipe.trailing"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        leading = Self.load(Self.leadingKey, from: defaults) ?? Self.defaultLeading
        trailing = Self.load(Self.trailingKey, from: defaults) ?? Self.defaultTrailing
    }

    /// Reads the edges again after a restore wrote them.
    func reload() {
        let leading = Self.load(Self.leadingKey, from: defaults) ?? Self.defaultLeading
        let trailing = Self.load(Self.trailingKey, from: defaults) ?? Self.defaultTrailing
        if leading != self.leading { self.leading = leading }
        if trailing != self.trailing { self.trailing = trailing }
    }

    func reset() {
        leading = Self.defaultLeading
        trailing = Self.defaultTrailing
    }

    /// The actions of an edge without gaps and without an action twice.
    static func actions(_ slots: [SwipeAction?]) -> [SwipeAction] {
        var seen: [SwipeAction] = []
        for case let action? in slots where !seen.contains(action) { seen.append(action) }
        return seen
    }

    private func save(_ slots: [SwipeAction?], key: String) {
        defaults.set(slots.map { $0?.rawValue ?? "" }, forKey: key)
    }

    private static func load(_ key: String, from defaults: UserDefaults) -> [SwipeAction?]? {
        guard let stored = defaults.stringArray(forKey: key) else { return nil }
        return stored.map { SwipeAction(rawValue: $0) }
    }
}
