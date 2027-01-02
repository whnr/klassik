import Foundation

/// Whether Klassik can reach the server, and the cause when it cannot (ADR 0061). ServerConnection provides
/// the immediate state for playback and the settled state for views.
enum OfflineState: Equatable, Sendable {
    case online
    case offline(Cause)

    enum Cause: Equatable, Sendable {
        /// This iPhone has no network.
        case noNetwork
        /// The network works, but favourites, scrobbles or playback got no answer.
        case serverDoesNotAnswer
        /// The listener chose Stay Offline.
        case chosen
    }

    /// The choice wins, because it holds until the listener turns it off. Without a network the server cannot
    /// answer, so the network comes before the server. A refusal is an answer and keeps Klassik online.
    init(dataMode: DataMode, trouble: ServerTrouble?, staysOffline: Bool) {
        if staysOffline {
            self = .offline(.chosen)
        } else if dataMode == .offline {
            self = .offline(.noNetwork)
        } else if trouble == .unreachable {
            self = .offline(.serverDoesNotAnswer)
        } else {
            self = .online
        }
    }

    var isOffline: Bool { self != .online }

    var line: String? {
        switch self {
        case .online: nil
        case .offline(.noNetwork): L("This iPhone has no network.")
        case .offline(.serverDoesNotAnswer): L("The server does not answer.")
        case .offline(.chosen): L("Offline, as you chose.")
        }
    }

    var stopLine: String? {
        switch self {
        case .online: nil
        case .offline(.noNetwork): L("No network. The rest of the queue is not on this iPhone.")
        case .offline(.serverDoesNotAnswer):
            L("The server does not answer. The rest of the queue is not on this iPhone.")
        case .offline(.chosen): L("Offline, as you chose. The rest of the queue is not on this iPhone.")
        }
    }

    var action: String {
        self == .offline(.chosen) ? L("Go Online") : L("Stay Offline")
    }
}

/// What of the library is on this iPhone: every track complete as a download or in the music cache (ADR 0061).
/// A recording counts only whole. A person, work or album has something on this iPhone when one of its recordings
/// is whole.
struct OnThisIPhone: Equatable, Sendable {
    /// The IDs of the tracks that are complete on the device. A partial file is not among them.
    private let tracks: Set<String>
    /// Composers and performers with a whole recording, by name. Built once, because a people page asks for each
    /// row and a person holds many recordings.
    private let people: Set<String>

    static let nothing = OnThisIPhone(index: WorkIndex(), tracks: [])

    init(index: WorkIndex, tracks: Set<String>) {
        self.tracks = tracks
        var people = Set<String>()
        if !tracks.isEmpty {
            for composer in index.composers {
                for work in composer.works {
                    for recording in work.recordings where Self.isWhole(recording.songs, in: tracks) {
                        people.insert(composer.name)
                        people.formUnion(recording.listedPerformers)
                    }
                }
            }
            for work in index.albumOnlyWorks {
                for recording in work.recordings where Self.isWhole(recording.songs, in: tracks) {
                    people.formUnion(recording.listedPerformers)
                }
            }
        }
        self.people = people
    }

    private static func isWhole(_ songs: [Song], in tracks: Set<String>) -> Bool {
        !songs.isEmpty && songs.allSatisfy { tracks.contains($0.id) }
    }

    /// Also for the recording of a whole album.
    func isWhole(_ recording: WorkIndex.Recording) -> Bool { Self.isWhole(recording.songs, in: tracks) }

    func isWhole(_ album: WorkIndex.Album) -> Bool { isWhole(album.recording) }

    func hasAny(_ work: WorkIndex.Work) -> Bool { work.recordings.contains(where: isWhole) }

    /// Each track of an album belongs to one index recording, by work and server album, as `recordingIDs` says.
    func hasAny(_ album: WorkIndex.Album) -> Bool {
        hasAny(album.recording)
    }

    /// An album can play its whole recordings even when the rest is not on this iPhone.
    func hasAny(_ recording: WorkIndex.Recording) -> Bool {
        if recording.isAlbum {
            return Self.recordings(in: recording.songs).contains { Self.isWhole($0, in: tracks) }
        }
        return isWhole(recording)
    }

    /// The IDs of the tracks whose recording is not whole. A whole album holds the tracks of several recordings.
    func missingTracks(of recording: WorkIndex.Recording) -> Set<String> {
        Self.missingTracks(of: recording, in: tracks)
    }

    /// The queue asks at each track change, so this needs no index.
    static func missingTracks(of recording: WorkIndex.Recording, in tracks: Set<String>) -> Set<String> {
        let parts = recording.isAlbum ? recordings(in: recording.songs) : [recording.songs]
        return Set(parts.filter { !isWhole($0, in: tracks) }.joined().map(\.id))
    }

    private static func recordings(in songs: [Song]) -> [[Song]] {
        Array(Dictionary(grouping: songs, by: WorkIndex.recordingID(of:)).values)
    }

    func hasAny(person name: String) -> Bool { people.contains(name) }
}
