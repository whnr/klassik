import Foundation

/// The screen edge that the timeline runs on. The listener picks it.
enum TimelineSide: String, CaseIterable, Identifiable, Sendable {
    case right
    case left

    static let standard = TimelineSide.right
    static let storageKey = "timeline.side"

    var id: Self { self }

    var title: String {
        switch self {
        case .right: L("Right")
        case .left: L("Left")
        }
    }
}

/// Where each movement sits on the timeline, and the place in the music under a point.
/// Points count down from the top of the bar. Times are in seconds.
struct TimelineBar: Sendable {
    struct Segment: Equatable, Sendable {
        var top: Double
        var height: Double
        var bottom: Double { top + height }
    }

    /// A movement and the seconds into it.
    struct Place: Equatable, Sendable {
        var movement: Int
        var seconds: Double
    }

    let durations: [Double]
    let segments: [Segment]

    /// One segment for each movement, as long as its share of the whole, with `gap` between two segments.
    init(durations: [Double], height: Double, gap: Double) {
        self.durations = durations
        let lengths = durations.map { max($0, 0) }
        let total = lengths.reduce(0, +)
        // Without lengths, each movement gets the same share, so the bar still shows how many there are.
        let shares = lengths.map { total > 0 ? $0 / total : 1 / Double(lengths.count) }
        let usable = max(height - gap * Double(max(lengths.count - 1, 0)), 0)
        var top = 0.0
        segments = shares.map { share in
            defer { top += share * usable + gap }
            return Segment(top: top, height: share * usable)
        }
    }

    /// How much of each movement has played, from 0 to 1.
    func played(movement: Int, position: Double) -> [Double] {
        durations.indices.map { index in
            if index < movement { return 1 }
            if index > movement || durations[index] <= 0 { return 0 }
            return min(max(position / durations[index], 0), 1)
        }
    }

    /// The place under a point. A point in a gap is the start of the movement below it. Above the bar is the
    /// start of the first movement, below it the end of the last one.
    func place(at y: Double) -> Place? {
        guard !segments.isEmpty else { return nil }
        let movement = segments.firstIndex { y < $0.bottom } ?? segments.count - 1
        let segment = segments[movement]
        let share = segment.height > 0 ? min(max((y - segment.top) / segment.height, 0), 1) : 0
        return Place(movement: movement, seconds: share * max(durations[movement], 0))
    }

    /// The centre of the scrub label: level with the finger, but whole on screen between `top` and `floor`.
    static func labelCentre(finger: Double, labelHeight: Double, top: Double, floor: Double) -> Double {
        let half = labelHeight / 2
        return max(min(finger, floor - half), top + half)
    }
}

/// What a touch on the timeline is, decided by how the finger moves. A vertical move scrubs; a tap plays the
/// movement under the finger; a sideways swipe changes nothing in the music.
enum TimelineTouch: Equatable, Sendable {
    case undecided
    case scrub
    case sideways

    /// How far a finger moves down or up before the touch scrubs, in points. A shorter brush of the edge stays a
    /// tap. The specimen's SCRUB_START in specimen.js.
    static let scrubStart = 24.0
    /// How far a finger moves sideways before the touch is no longer a tap, in points.
    static let sidewaysLimit = 8.0

    /// What the timeline does when the finger lifts.
    enum Action: Equatable, Sendable {
        case nothing
        case play(movement: Int)
        case seek(TimelineBar.Place)
    }

    /// The touch after the finger moved by `dx` and `dy` from where it went down. Once decided, it stays.
    func moved(dx: Double, dy: Double) -> TimelineTouch {
        guard self == .undecided else { return self }
        if abs(dy) > Self.scrubStart, abs(dy) > abs(dx) { return .scrub }
        // A slanted drag that moves mostly down or up stays open, so it can still scrub after the scrub start.
        if abs(dx) > Self.sidewaysLimit, abs(dx) >= abs(dy) { return .sideways }
        return .undecided
    }

    /// What the timeline does when the finger lifts `dx` points sideways from where it went down.
    func end(at place: TimelineBar.Place?, dx: Double) -> Action {
        switch self {
        // A slanted brush that lifts before the scrub start is no tap.
        case .undecided where abs(dx) > Self.sidewaysLimit: .nothing
        case .undecided: place.map { .play(movement: $0.movement) } ?? .nothing
        case .scrub: place.map { .seek($0) } ?? .nothing
        // The window handles horizontal Back gestures, including their cancellation.
        case .sideways: .nothing
        }
    }
}
