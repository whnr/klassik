import SwiftUI
import Testing
import UIKit

@testable import Klassik

/// The filter and edit sheets present as the Chronology works sheet does. A floating iOS sheet draws its own
/// shape; a custom corner clips only the background inside it, and the page shows through at the corners.
@MainActor
struct SheetPresentationTests {
    @Test func theSheetFrameKeepsTheSystemCornerOfTheWorksSheet() async throws {
        let frame = try await presentation { Color.clear.sheetFrame() }
        let works = try await presentation { Color.clear.systemSheet([.medium, .large], background: .backgroundPage) }

        #expect(frame.preferredCornerRadius == nil)
        #expect(frame.preferredCornerRadius == works.preferredCornerRadius)
        #expect(frame.prefersGrabberVisible == works.prefersGrabberVisible)
    }

    @Test func theSheetFrameIsTallerOnlyAtTheAccessibilitySizes() {
        for size in DynamicTypeSize.allCases {
            #expect(SheetFrameHeight.ratio(at: size) == (size >= .accessibility1 ? 0.85 : 0.5), "\(size)")
        }
    }

    /// The sheet controller that UIKit gets when a page presents the content.
    private func presentation(
        @ViewBuilder of content: @escaping () -> some View
    ) async throws -> UISheetPresentationController {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let page = UIHostingController(rootView: Color.clear.sheet(isPresented: .constant(true), content: content))
        window.rootViewController = page
        window.isHidden = false
        defer { window.isHidden = true }
        for _ in 0..<100 where page.presentedViewController == nil {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let presented = try #require(page.presentedViewController, "The sheet does not present")
        let sheet = try #require(presented.sheetPresentationController)
        presented.dismiss(animated: false)
        return sheet
    }
}
