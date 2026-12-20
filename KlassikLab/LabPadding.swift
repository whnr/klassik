import Foundation
import KlassikEngine

/// The Lab keeps estimates in memory. Original files and library data never receive estimates.
enum LabPadding {
    static let settings = PaddingTrim.settings

    typealias Input = PaddingTrim.Input

    struct Plan: Sendable {
        var ranges: [Range<Int64>]
        var lines: [String]
    }

    static func inspect(_ url: URL, suffix: String) throws -> Input {
        try PaddingTrim.inspect(url, suffix: suffix, settings: settings)
    }

    static func plan(_ inputs: [Input]) -> Plan {
        let lines = inputs.indices.dropLast().map { index -> String in
            let prefix = "Boundary \(index + 1) → \(index + 2): "
            switch PaddingTrim.boundary(inputs[index], inputs[index + 1]) {
            case .gate(let tail, let head):
                return prefix + "gate \(label(tail))/\(label(head)); padding skipped; cut 0 samples"
            case .unavailable:
                return prefix + "gate keep; padding unavailable; cut 0 samples"
            case .ambiguous:
                return prefix + "gate pass; padding ambiguous; cut 0 samples"
            case .cut(let end, let start):
                return prefix + "gate pass; end of file \(index + 1): padding \(end.paddingSamples) samples; "
                    + "cut \(end.cutSamples) samples; "
                    + "start of file \(index + 2): padding \(start.paddingSamples) samples; "
                    + "cut \(start.cutSamples) samples"
            }
        }
        return Plan(ranges: PaddingTrim.ranges(inputs), lines: lines)
    }

    /// The cuts of a streamed case. A count stays 0 until the engine has decoded that edge.
    static func streamedLines(count: Int, cuts: [Int: PaddingTrim.Cuts]) -> [String] {
        (0..<max(count - 1, 0)).map { index in
            let tail = cuts[index]?.tail ?? 0
            let head = cuts[index + 1]?.head ?? 0
            return "Boundary \(index + 1) → \(index + 2): streamed; end of file \(index + 1): cut \(tail) samples; "
                + "start of file \(index + 2): cut \(head) samples"
        }
    }

    private static func label(_ gate: GaplessGate) -> String {
        switch gate {
        case .workaround: "pass"
        case .skip(let reason): reason.rawValue
        }
    }
}
