import SwiftUI
import Testing
import UIKit

@testable import Klassik

/// The accessibility shape of a chip that a line breaks: VoiceOver reads it in screen coordinates, so it must
/// follow the chip when the paragraph moves without a new layout, as in a scroll.
@MainActor
struct ChipParagraphViewTests {
    @Test func theFocusShapeOfABrokenChipFollowsAScroll() throws {
        let term = Search.Term(scope: .performers, name: "Sine Wave Chamber Orchestra of the Testing Philharmonic")
        let paragraph = ConditionParagraph(conditions: [Search.Condition(terms: [term])], joining: nil)
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let scroll = UIScrollView(frame: window.bounds)
        scroll.contentSize = CGSize(width: 400, height: 2000)
        scroll.contentInsetAdjustmentBehavior = .never
        window.addSubview(scroll)
        let view = ChipParagraphView()
        view.apply(paragraph, remove: { _, _ in }, toggle: { _ in }, typeSize: .large)
        let size = view.size(fitting: 150)
        view.frame = CGRect(origin: CGPoint(x: 20, y: 300), size: size)
        scroll.addSubview(view)
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        let elements = try #require(view.accessibilityElements as? [UIAccessibilityElement])
        let chip = try #require(elements.first { $0.accessibilityIdentifier == "filter-chip" })
        let before = try #require(chip.accessibilityPath, "The chip does not break over two lines").bounds
        let top = view.convert(CGPoint.zero, to: scene.screen.coordinateSpace).y
        #expect(before.minY >= top - 0.5 && before.maxY <= top + view.bounds.height + 0.5, "\(before), view at \(top)")

        let start = scroll.contentOffset.y
        scroll.contentOffset = CGPoint(x: 0, y: start + 120)
        let after = try #require(chip.accessibilityPath).bounds

        #expect(abs(after.minY - (before.minY - 120)) < 0.5, "\(before.minY) to \(after.minY)")
        #expect(abs(after.minX - before.minX) < 0.5)
        #expect(abs(after.height - before.height) < 0.5)
    }
}
