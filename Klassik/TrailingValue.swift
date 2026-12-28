import SwiftUI

/// The label wraps in its own column and the value keeps the trailing column. The value
/// wraps under the label only when it does not fit beside a label of `Layout.listCompactNameShare` of the width.
struct TrailingValue: LabeledContentStyle {
    var alignment: VerticalAlignment = .firstTextBaseline

    func makeBody(configuration: Configuration) -> some View {
        Columns(alignment: alignment) {
            configuration.label
            configuration.content.foregroundStyle(.secondary)
        }
    }

    private struct Columns: SwiftUI.Layout {
        let alignment: VerticalAlignment

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            frames(width: proposal.width, subviews: subviews).size
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews).frames) {
                subview.place(
                    at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                    proposal: ProposedViewSize(frame.size))
            }
        }

        /// Compact people lines centre their count beside the name, as the disclosure caret does.
        private func frames(width: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
            guard let name = subviews.first else { return (.zero, []) }
            guard subviews.count > 1 else {
                let size = name.sizeThatFits(ProposedViewSize(width: width, height: nil))
                return (CGSize(width: width ?? size.width, height: size.height), [CGRect(origin: .zero, size: size)])
            }
            let count = subviews[1]
            let counted = count.sizeThatFits(.unspecified)
            let gap = Layout.rowGap
            let total = width ?? (name.sizeThatFits(.unspecified).width + gap + counted.width)
            if counted.width + gap <= total * (1 - Layout.listCompactNameShare) {
                let room = ProposedViewSize(width: total - counted.width - gap, height: nil)
                let named = name.sizeThatFits(room)
                let nameGuide = name.dimensions(in: room)[alignment]
                let countGuide = count.dimensions(in: .unspecified)[alignment]
                let guide = max(nameGuide, countGuide)
                let nameFrame = CGRect(origin: CGPoint(x: 0, y: guide - nameGuide), size: named)
                let countFrame = CGRect(
                    origin: CGPoint(x: total - counted.width, y: guide - countGuide), size: counted)
                return (CGSize(width: total, height: max(nameFrame.maxY, countFrame.maxY)), [nameFrame, countFrame])
            }
            let named = name.sizeThatFits(ProposedViewSize(width: total, height: nil))
            let wrapped = count.sizeThatFits(ProposedViewSize(width: total, height: nil))
            let top = named.height + Layout.rowLineGap
            let countFrame = CGRect(origin: CGPoint(x: total - wrapped.width, y: top), size: wrapped)
            return (
                CGSize(width: total, height: countFrame.maxY),
                [CGRect(origin: .zero, size: named), countFrame]
            )
        }
    }
}
