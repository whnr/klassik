import Darwin
import Foundation

/// Temporary trace for the draft filter measurement. Report after the watch stops to avoid console I/O in a gap.
enum FilterProbe {
    struct Stamp: Sendable {
        let wall: UInt64
        let cpu: UInt64
    }

    struct Span: Sendable {
        let name: String
        let start: Stamp
        let end: Stamp

        var wall: UInt64 { end.wall - start.wall }
        var cpu: UInt64 { end.cpu - start.cpu }
    }

    @MainActor static var active = false
    @MainActor static var utilityBuild = false
    @MainActor static var spans: [Span] = []

    static func stamp() -> Stamp {
        var cpu = timespec()
        precondition(clock_gettime(CLOCK_THREAD_CPUTIME_ID, &cpu) == 0)
        return Stamp(
            wall: clock_gettime_nsec_np(CLOCK_UPTIME_RAW),
            cpu: UInt64(cpu.tv_sec) * 1_000_000_000 + UInt64(cpu.tv_nsec))
    }

    @MainActor static func begin() -> Stamp? { active ? stamp() : nil }

    @MainActor static func end(_ name: String, _ start: Stamp?) {
        guard let start else { return }
        spans.append(Span(name: name, start: start, end: stamp()))
    }
}
