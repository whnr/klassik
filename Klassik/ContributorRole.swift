import Foundation

extension Song.Contributor {
    /// The role that the role tag names. Every reader asks this, so a tag with other letter case or with spaces at its
    /// ends is one role everywhere.
    enum Role: Hashable, Sendable {
        case composer, conductor, arranger, lyricist, performer
        /// A role that Klassik does not know, such as "director", in lower case. The text is empty for an empty tag.
        case other(String)

        /// Pairs each known key with its role.
        private static let known: [String: Role] = Dictionary(
            uniqueKeysWithValues: [Role.composer, .conductor, .arranger, .lyricist, .performer].map { ($0.key, $0) })

        init(tag: String) {
            let key = tag.trimmingCharacters(in: .whitespaces).lowercased()
            self = Self.known[key] ?? .other(key)
        }

        /// The role in lower case, as OpenSubsonic names it.
        var key: String {
            switch self {
            case .composer: "composer"
            case .conductor: "conductor"
            case .arranger: "arranger"
            case .lyricist: "lyricist"
            case .performer: "performer"
            case .other(let key): key
            }
        }
    }

    /// `role` stays as tagged, for the library cache and the raw tags view.
    var typedRole: Role { Role(tag: role) }

    /// The instrument, voice or group of the subRole tag as tagged, or nil when the tag names none.
    var instrument: String? {
        let text = (subRole ?? "").trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}

/// Tags that differ only in letter case are one value with one spelling.
enum Spelling {
    /// The spelling with the highest count. A tie takes the first in text order, so a scan in another order gives the
    /// same spelling.
    static func mostCommon(_ counts: [String: Int]) -> String? {
        counts.min { ($1.value, $0.key) < ($0.value, $1.key) }?.key
    }
}
