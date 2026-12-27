import SwiftUI

/// The button beside the back button that brings back the page that Back left. It shows only while there is such a
/// page.
struct ForwardItem: ToolbarContent {
    let next: Page?

    var body: some ToolbarContent {
        if let next {
            ToolbarItem(placement: .topBarLeading) { ForwardButton(page: next) }
        }
    }
}

/// Puts the forward button into the bar of a page. The system draws the back button of the page before it.
struct PageForward: ViewModifier {
    @Environment(AppNavigator.self) private var navigator
    let place: Place

    func body(content: Content) -> some View {
        let next = navigator.nextPage(in: place)
        content.toolbar { ForwardItem(next: next) }
    }
}

private struct ForwardButton: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let page: Page

    var body: some View {
        Button {
            guard let step = navigator.forwardStep else { return }
            Task { await model.goForward(step, with: navigator) }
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
    func goForward(_ step: AppNavigator.ForwardStep, with navigator: AppNavigator) async {
        // A person page waits for its local picture, as every person link does.
        await preparePortrait(for: step.page)
        navigator.goForward(step)
    }
}
