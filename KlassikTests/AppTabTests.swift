import Testing
import UIKit

@testable import Klassik

@MainActor
struct AppTabTests {
    /// A search tab stands apart from the capsule, so every tab is a plain one.
    @Test func everyTabIsAPlainTab() {
        for tab in AppTab.allCases {
            #expect(!(tab.systemTab(UIViewController()) is UISearchTab))
        }
    }

    @Test func everyTabKeepsItsTitleAndIdentifier() {
        for tab in AppTab.allCases {
            let item = tab.systemTab(UIViewController())
            #expect(item.title == tab.title)
            #expect(item.identifier == tab.rawValue)
        }
    }

    /// Chronology shows the specimen lifelines as a template, so the tab bar tints it like the system symbols.
    @Test func chronologyDrawsTheLifelines() throws {
        #expect(AppTab.chronology.systemTab(UIViewController()).image != nil)
        let image = try #require(UIImage(named: "Chronology"))
        #expect(image.renderingMode == .alwaysTemplate)
    }
}
