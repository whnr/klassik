import Foundation
import KlassikEngine

/// The Lab keeps estimates in memory. Original files and library data never receive estimates.
enum LabPadding {
    static let settings = PaddingDetector.Settings()

    struct Input: Sendable {
        var gate: GaplessGate
        var range: Range<Int64>
        var sampleRate: Double
        var channels: Int
        var scan: StoredScan?
    }

    struct Plan: Sendable {
        var ranges: [Range<Int64>]
        var lines: [String]
    }

    static func plan(_ inputs: [Input]) -> Plan {
        var result = Plan(ranges: inputs.map(\.range), lines: [])
        for index in inputs.indices.dropLast() {
            let tail = inputs[index]
            let head = inputs[index + 1]
            let prefix = "Boundary \(index + 1) → \(index + 2): "
            guard tail.gate == .workaround, head.gate == .workaround else {
                result.lines.append(
                    prefix + "gate \(label(tail.gate))/\(label(head.gate)); padding skipped; cut 0 samples")
                continue
            }
            guard tail.sampleRate == head.sampleRate, tail.channels == head.channels,
                let end = tail.scan?.tail, let start = head.scan?.head
            else {
                result.lines.append(prefix + "gate keep; padding unavailable; cut 0 samples")
                continue
            }
            guard end.outcome != .ambiguous, start.outcome != .ambiguous else {
                result.lines.append(prefix + "gate pass; padding ambiguous; cut 0 samples")
                continue
            }
            result.ranges[index] = result.ranges[index].lowerBound..<(tail.range.upperBound - Int64(end.cutSamples))
            result.ranges[index + 1] = (head.range.lowerBound + Int64(start.cutSamples))..<head.range.upperBound
            result.lines.append(
                prefix + "gate pass; end of file \(index + 1): padding \(end.paddingSamples) samples; "
                    + "cut \(end.cutSamples) samples; start of file \(index + 2): padding \(start.paddingSamples) samples; "
                    + "cut \(start.cutSamples) samples")
        }
        return result
    }

    private static func label(_ gate: GaplessGate) -> String {
        switch gate {
        case .workaround: "pass"
        case .skip(let reason): reason.rawValue
        }
    }

}
