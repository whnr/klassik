import SwiftUI

/// The heading of a section that folds. A folded section keeps its heading and drops its rows. Reduce Motion gets the
/// short cross-fade.
struct FoldHeading: View {
    let title: String
    /// The key of the section: `SummaryLine` scrolls to it.
    let section: String
    let count: Int
    let top: CGFloat
    @Binding var folds: SectionFolds
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CountedHeading(title, count: count, fold: (folds.isFolded(section), { toggle() }), top: top)
            .id(section)
    }

    private func toggle() {
        withAnimation(Motion.open.animation(reduceMotion: reduceMotion)) { folds.toggle(section) }
    }
}
