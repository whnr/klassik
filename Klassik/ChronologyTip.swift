import SwiftUI

extension Chronology {
    /// The line that the tip of the page points at: the composer in focus, or the first line of the overview.
    func tipLine(in pose: ChronologyPose, focus: Composer?) -> CGRect? {
        let camera = pose.camera
        let lane = focus.map { composers.firstIndex(of: $0) } ?? composers.indices.first
        guard let lane, lanes(in: camera).contains(lane) else { return nil }
        let top = max(0, camera.y(composers[lane].born))
        let bottom = min(camera.height, camera.y(composers[lane].end(now: now)))
        return CGRect(
            x: camera.x(lane) - Layout.line / 2, y: top, width: Layout.line, height: max(Layout.line, bottom - top))
    }
}

/// The line that the tip points at, in the frame of the chart. Nil while the chart moves or a finger scrubs.
/// Only the tip reads it, so the start and the end of a move draw nothing else again.
@MainActor @Observable
final class ChronologyTipLine {
    var frame: CGRect?
}

struct ComposerLineTip: ViewModifier {
    let line: ChronologyTipLine
    let isOffered: Bool

    func body(content: Content) -> some View {
        // An empty part is out of view, so no tip opens there and an open one closes. The page keeps its turn.
        content.tip(.composerLine, at: line.frame ?? .zero, when: isOffered)
    }
}
