import Foundation

/// The roles that the standard contributor fields tag: the subRole of each performer, and the conductor, lyricist and
/// arranger roles. A role is one key in lower case; tags that differ only in letter case are one role, spelled as
/// most tracks spell it. A role belongs to the person that the tag names, so a role condition on a people page asks
/// what that person did, and a role condition on a recording asks whether anybody on it did.
struct RoleTags: Sendable {
    /// The main roles that a role condition can name besides the subRoles.
    static let mainRoles: Set<String> = ["arranger", "conductor", "lyricist"]

    /// The spelling of each subRole key.
    private(set) var spelling: [String: String] = [:]
    /// For each recording ID, each person on it with the role keys that they hold there.
    private var held: [String: [String: Set<String>]] = [:]
    /// For each recording ID, every role key that someone holds on it.
    private var onRecording: [String: Set<String>] = [:]

    init() {}

    init(composers: [WorkIndex.Composer]) {
        var spellings: [String: [String: Int]] = [:]
        for recording in composers.lazy.flatMap(\.works).flatMap(\.recordings) {
            for contributor in recording.songs.flatMap({ $0.contributors ?? [] }) {
                guard let key = Self.key(of: contributor), !contributor.artist.name.isEmpty else { continue }
                if let tag = Self.subRole(of: contributor) { spellings[key, default: [:]][tag, default: 0] += 1 }
                held[recording.id, default: [:]][contributor.artist.name, default: []].insert(key)
                onRecording[recording.id, default: []].insert(key)
            }
        }
        spelling = spellings.mapValues { counts in
            counts.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key ?? ""
        }
    }

    /// The role key of a contributor: a performer's subRole, or the conductor, lyricist or arranger role.
    static func key(of contributor: Song.Contributor) -> String? {
        let role = contributor.role.trimmingCharacters(in: .whitespaces).lowercased()
        if role == "performer" { return subRole(of: contributor)?.lowercased() }
        return mainRoles.contains(role) ? role : nil
    }

    private static func subRole(of contributor: Song.Contributor) -> String? {
        guard contributor.role.trimmingCharacters(in: .whitespaces).lowercased() == "performer" else { return nil }
        let sub = (contributor.subRole ?? "").trimmingCharacters(in: .whitespaces)
        return sub.isEmpty ? nil : sub
    }

    /// The subRoles as tagged, one spelling each.
    var subRoles: [String] { Array(spelling.values) }

    /// The main roles that someone holds in the library.
    var heldMainRoles: Set<String> {
        Set(onRecording.values.flatMap { $0 }).intersection(Self.mainRoles)
    }

    /// Whether anybody on the recording holds the role.
    func occurs(_ role: String, on recording: String) -> Bool {
        onRecording[recording]?.contains(role.lowercased()) == true
    }

    /// Whether the person holds the role on the recording.
    func holds(_ person: String, _ role: String, on recording: String) -> Bool {
        held[recording]?[person]?.contains(role.lowercased()) == true
    }

    /// The recordings on which someone holds the role.
    func recordings(holding role: String) -> [String] {
        let key = role.lowercased()
        return onRecording.compactMap { $0.value.contains(key) ? $0.key : nil }
    }

    /// The role keys that the person holds on the recording.
    func roles(of person: String, on recording: String) -> Set<String> {
        held[recording]?[person] ?? []
    }
}
