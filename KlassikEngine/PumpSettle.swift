/// Holds the test pump back from audio that has just been scheduled. An offline node takes scheduled audio on its own
/// thread and gives no sign when it has it. A render before that puts silence in place of the audio. A short fixed time
/// makes this loss less likely, but it cannot rule it out.
struct PumpSettle {
    /// Far above the 0.2 milliseconds that a node was seen to need on a busy CI Mac.
    static let time = Duration.milliseconds(10)

    /// The first frame of each new buffer or segment, and when a render may reach it.
    private var fresh: [(start: Int64, due: ContinuousClock.Instant)] = []

    /// Records audio from `start` on. `now` is a time after the schedule call returned.
    mutating func scheduled(from start: Int64, at now: ContinuousClock.Instant) {
        fresh.append((start, now + Self.time))
    }

    /// Whether a render up to the frame `end` leaves out all audio that is still new.
    mutating func allows(_ end: Int64, at now: ContinuousClock.Instant) -> Bool {
        fresh.removeAll { $0.due <= now }
        return fresh.allSatisfy { $0.start >= end }
    }
}
