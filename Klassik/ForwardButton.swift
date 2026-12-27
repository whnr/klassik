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
        guard let visit = navigator.forwardVisit(in: place) else { return }
        Task { await model.openForward(visit, navigator: navigator) }
    }
}

extension AppModel {
    /// A person page waits for its local picture, as every person link does.
    func openForward(
        _ visit: AppNavigator.ForwardVisit, navigator: AppNavigator, outcome: ForwardOutcome = .commit,
        animation: ForwardAnimation = .system
    ) async {
        if outcome == .commit { await preparePortrait(for: visit.page) }
        switch animation {
        case .system: navigator.goForward(visit, outcome: outcome)
        case .settled: withoutAnimation { navigator.goForward(visit, outcome: outcome) }
        }
    }
}

enum ForwardAnimation {
    case system
    case settled
}
