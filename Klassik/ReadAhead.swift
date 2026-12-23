import Foundation

/// The tracks to prepare after the one that plays, in the order of the queue (ADR 0060).
enum ReadAhead {
    /// Normal mode prepares the rest of the current work or album and all of the next queue item.
    /// A constrained mode prepares exactly the next audible track, also across a work boundary.
    static func plan(_ item: QueueItem, movement: Int, upNext: [QueueItem], mode: DataMode) -> [Song] {
        let rest = Array(item.recording.songs.dropFirst(movement + 1))
        let next = upNext.first?.recording.songs ?? []
        switch mode {
        case .normal:
            // A queue item that repeats tracks of the current one prepares them once.
            var seen = Set(item.recording.songs.prefix(movement + 1).map(\.id))
            return (rest + next).filter { seen.insert($0.id).inserted }
        case .constrained: return Array((rest + next).prefix(1))
        case .offline: return []
        }
    }
}
