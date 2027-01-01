import SwiftUI

/// The button beside the back button that brings back the page that Back left. It shows only while there is such a
/// page.
struct ForwardItem: ToolbarContent {
    let tab: AppTab
    let next: Page?

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Group {
                if let next { ForwardButton(tab: tab, page: next) }
            }
            .transition(.identity)
            .transaction {
                $0.animation = nil
                $0.disablesAnimations = true
            }
        }
    }
}

/// Puts the forward button into the bar of a page. The system draws the back button of the page before it.
struct PageForward: ViewModifier {
    @Environment(AppNavigator.self) private var navigator
    let tab: AppTab

    func body(content: Content) -> some View {
        let next = navigator.nextPage(in: tab)
        content.toolbar { ForwardItem(tab: tab, next: next) }
    }
}

private struct ForwardButton: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let tab: AppTab
    let page: Page

    var body: some View {
        Button(action: open) {
            Image(systemName: "chevron.forward")
                .fontWeight(.semibold)
        }
        // It looks as the system back button beside it does, which takes no tint of the app.
        .tint(.primary)
        .accessibilityLabel(L("Forward, \(page.backTitle(in: model.library))"))
        .accessibilityIdentifier("page-forward")
    }

    private func open() {
        let pages = navigator.pages(in: tab)
        Task {
            // A person page waits for its local picture, as every person link does.
            await model.preparePortrait(for: page)
            // The listener can open or leave a page during the wait.
            guard navigator.selection == tab, navigator.pages(in: tab) == pages,
                navigator.nextPage(in: tab) == page
            else { return }
            navigator.goForward(in: tab)
        }
    }
}
