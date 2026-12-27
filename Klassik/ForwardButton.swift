import SwiftUI

/// The button beside the back button that brings back the page that Back left. It shows only while there is such a
/// page.
struct ForwardItem: ToolbarContent {
    let place: Place
    let next: Page?

    var body: some ToolbarContent {
        if let next {
            ToolbarItem(placement: .topBarLeading) { ForwardButton(place: place, page: next) }
        }
    }
}

/// Puts the forward button into the bar of a page. The system draws the back button of the page before it.
struct PageForward: ViewModifier {
    @Environment(AppNavigator.self) private var navigator
    let place: Place

    func body(content: Content) -> some View {
        let next = navigator.nextPage(in: place)
        content.toolbar { ForwardItem(place: place, next: next) }
    }
}

private struct ForwardButton: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let place: Place
    let page: Page

    var body: some View {
        Button {
            Task { await model.goForward(to: page, in: place, with: navigator) }
        } label: {
            Image(systemName: "chevron.forward")
                .fontWeight(.semibold)
        }
        // It looks as the system back button beside it does, which takes no tint of the app.
        .tint(.primary)
        .accessibilityLabel(L("Forward, \(page.backTitle(in: model.library))"))
        .accessibilityIdentifier("page-forward")
    }
}

extension AppModel {
    /// The one action of the forward button and of the swipe from the right edge.
    func goForward(to page: Page, in place: Place, with navigator: AppNavigator) async {
        let pages = navigator.pages(in: place)
        // A person page waits for its local picture, as every person link does.
        await preparePortrait(for: page)
        // The listener can open or leave a page during the wait.
        guard navigator.selection == place, navigator.pages(in: place) == pages,
            navigator.nextPage(in: place) == page
        else { return }
        navigator.goForward(in: place)
    }
}
