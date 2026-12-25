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
        let works = try await presentation { Color.clear.systemSheet([.medium, .large]) }

        #expect(frame.preferredCornerRadius == nil)
        #expect(frame.preferredCornerRadius == works.preferredCornerRadius)
        #expect(frame.prefersGrabberVisible == works.prefersGrabberVisible)
    }

    @Test func theSheetFrameIsTallerOnlyAtTheAccessibilitySizes() {
        for size in DynamicTypeSize.allCases {
            #expect(SheetFrameHeight.ratio(at: size) == (size >= .accessibility1 ? 0.85 : 0.5), "\(size)")
        }
    }

    /// The elevated ground must stand apart from the page, and its rows from the ground, in every appearance.
    @Test(arguments: [ColorScheme.light, .dark])
    func aSheetLiesAboveThePageWithGroupedRows(scheme: ColorScheme) {
        var page = EnvironmentValues()
        page.colorScheme = scheme
        var sheet = page
        sheet.paletteOverrides = Palette.sheetGrounds(in: page)
        let elevated = Palette.backgroundElevated.resolve(in: page)
        let grouped = Palette.backgroundGrouped.resolve(in: page)

        #expect(elevated != grouped)
        #expect(elevated != Palette.backgroundPage.resolve(in: page))
        #expect(Palette.backgroundPage.resolve(in: sheet) == elevated)
        #expect(Palette.backgroundElevated.resolve(in: sheet) == elevated)
        #expect(Palette.backgroundRow.resolve(in: sheet) == grouped)
        #expect(Palette.fillQuiet.resolve(in: sheet) == grouped)
        #expect(Palette.textPrimary.resolve(in: sheet) == Palette.textPrimary.resolve(in: page))
    }

    /// The shared presentation gives its content the grounds of the sheet.
    @Test func theSheetFrameGivesItsContentTheSheetGrounds() async throws {
        let probe = GroundProbe()
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: GroundProbeView(probe: probe).sheetFrame())
        window.isHidden = false
        defer { window.isHidden = true }
        for _ in 0..<100 where probe.isInSheet == nil {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(probe.isInSheet == true)
        #expect(probe.row != nil)
        #expect(probe.row == probe.grouped)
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

/// What a view inside a sheet reads from its environment.
@MainActor
private final class GroundProbe {
    var isInSheet: Bool?
    var row: Color.Resolved?
    var grouped: Color.Resolved?
}

private struct GroundProbeView: View {
    let probe: GroundProbe
    @Environment(\.self) private var environment

    var body: some View {
        Color.clear.onAppear {
            probe.isInSheet = environment.isInSheet
            probe.row = Palette.backgroundRow.resolve(in: environment)
            probe.grouped = Palette.backgroundGrouped.resolve(in: environment)
        }
    }
}
