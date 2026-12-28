import SwiftUI

/// The sentence over the results. A tap on a count unfolds its section and brings the `FoldHeading` of the section to
/// the top. "reset filters" takes the conditions away.
struct SummaryLine: View {
    /// The sentence without its end.
    let sentence: String
    /// The counts of the sentence that are links.
    let counts: [SectionCount]
    let sections: [SectionRows]
    let isEmpty: Bool
    let identifier: String
    let proxy: ScrollViewProxy
    @Binding var folds: SectionFolds
    /// Nil on a page without conditions: the sentence then has no reset link.
    let reset: (() -> Void)?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(text)
            .typeStyle(.body)
            .foregroundStyle(Palette.textPrimary)
            .environment(
                \.openURL,
                OpenURLAction { url in
                    if let section = SectionSentence.key(of: url) {
                        open(section)
                    } else {
                        reset?()
                    }
                    return .handled
                }
            )
            .pageEdges(bottom: isEmpty ? 0 : Layout.listFirstGap)
            .listRowSeparator(.hidden)
            .accessibilityIdentifier(identifier)
    }

    private var text: AttributedString {
        ListPageSummary.text(
            sentence, counts: counts, canReset: reset != nil, style: LinkStyle(contrast: contrast))
    }

    private func open(_ section: String) {
        withAnimation(Motion.open.animation(reduceMotion: reduceMotion)) { folds.open(section) }
        let rows = folds.rows(above: section, in: sections)
        Task {
            await Task.yield()
            Motion.scroll(passing: rows, reduceMotion: reduceMotion) { proxy.scrollTo(section, anchor: .top) }
        }
    }
}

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

/// The text of a `SummaryLine`. With conditions it ends with the link "reset filters".
enum ListPageSummary {
    static let reset = URL(string: "klassik-list:reset")

    static func text(
        _ sentence: String, counts: [SectionCount] = [], canReset: Bool, style: LinkStyle
    ) -> AttributedString {
        var text = SectionSentence.link(sentence, counts: counts, style: style)
        if canReset {
            text += AttributedString("; ") + style.link(AttributedString(L("reset filters")), to: reset)
        }
        text += AttributedString(".")
        return text
    }
}
