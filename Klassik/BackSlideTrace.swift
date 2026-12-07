import CoreGraphics

/// How the outgoing page of a cross-tab Back moved. A tab change is a slide only when the eye sees the page between
/// its two ends. The walk reads the summary, because every other check sees only where Back lands.
struct BackSlideTrace {
    enum Outcome: String {
        case running, slide, cancel, replace
    }

    /// The tab changed with no page on top of it.
    static let replaced = BackSlideTrace(width: 0, ended: true)

    let width: CGFloat
    private var drag: Set<CGFloat> = []
    private var settle: Set<CGFloat> = []
    private var ended = false
    private var completes = false

    init(width: CGFloat) {
        self.width = width
    }

    private init(width: CGFloat, ended: Bool) {
        self.width = width
        self.ended = ended
        completes = ended
    }

    /// The finger moved the page to this offset.
    mutating func dragged(to offset: CGFloat) {
        if between(offset) { drag.insert(offset) }
    }

    /// The page showed at this offset while it settled.
    mutating func settled(at offset: CGFloat) {
        if between(offset) { settle.insert(offset) }
    }

    mutating func ended(completes: Bool) {
        ended = true
        self.completes = completes
    }

    var outcome: Outcome {
        guard ended else { return .running }
        guard completes else { return .cancel }
        return drag.isEmpty && settle.isEmpty ? .replace : .slide
    }

    var summary: String {
        "\(outcome.rawValue) drag=\(drag.count) settle=\(settle.count)"
    }

    /// Offsets at the ends show a whole page, so they prove no movement.
    private func between(_ offset: CGFloat) -> Bool {
        offset > 0.5 && offset < width - 0.5
    }
}
