import Darwin
import Foundation

/// Temporary trace for the draft filter measurement. Report after the watch stops to avoid console I/O in a gap.
@MainActor
enum FilterProbe {
    struct Stamp {
        let wall: UInt64
        let cpu: UInt64
    }

    struct Span {
        let name: String
        let start: Stamp
        let end: Stamp

        var wall: UInt64 { end.wall - start.wall }
        var cpu: UInt64 { end.cpu - start.cpu }
    }

    static var active = false
    static var spans: [Span] = []

    static func stamp() -> Stamp {
        var cpu = timespec()
        precondition(clock_gettime(CLOCK_THREAD_CPUTIME_ID, &cpu) == 0)
        return Stamp(
            wall: DispatchTime.now().uptimeNanoseconds,
            cpu: UInt64(cpu.tv_sec) * 1_000_000_000 + UInt64(cpu.tv_nsec))
    }

    static func begin() -> Stamp? { active ? stamp() : nil }

    static func end(_ name: String, _ start: Stamp?) {
        guard let start else { return }
        spans.append(Span(name: name, start: start, end: stamp()))
    }
}
