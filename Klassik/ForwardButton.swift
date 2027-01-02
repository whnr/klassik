import SwiftUI

/// A stable set of leading items lets iOS match the glass discs across page transitions.
/// Pushed pages keep the system Back, with its history menu and swipe gesture.
struct PageWay: ViewModifier {
    enum Level { case root, pushed }

    @Environment(AppNavigator.self) private var navigator
    let tab: AppTab
    let level: Level

    func body(content: Content) -> some View {
        content
            .toolbar(id: "way") {
                if level == .root {
                    ToolbarItem(id: "back", placement: .topBarLeading) {
                        RootBackButton(tab: tab, target: navigator.backTarget(for: tab))
                    }
                    ToolbarSpacer(.fixed, placement: .topBarLeading)
                }
                ToolbarItem(id: "forward", placement: .topBarLeading) {
                    ForwardButton(tab: tab, page: navigator.nextPage(in: tab))
                }
            }
    }
}

private struct RootBackButton: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.tabBackTransition) private var backTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tab: AppTab
    let target: AppNavigator.Origin?

    var body: some View {
        Button(action: goBack) {
            // The system back button of iOS 27 draws the chevron only. The label keeps the name.
            Image(systemName: "chevron.backward")
                .fontWeight(.semibold)
        }
        .disabled(target == nil)
        // The system back button draws in the primary colour, not in the tint of the app.
        .tint(.primary)
        .accessibilityLabel(target?.page?.backTitle(in: model.library) ?? target?.tab.title ?? L("Back"))
        .accessibilityIdentifier(target == nil ? "no-back" : "place-back")
    }

    private func goBack() {
        guard target != nil else { return }
        if let backTransition {
            backTransition.perform(reduceMotion: reduceMotion) { navigator.goBack(from: tab) }
        } else {
            navigator.goBack(from: tab)
        }
    }
}

/// Brings back the page that Back left.
private struct ForwardButton: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let tab: AppTab
    let page: Page?

    var body: some View {
        Button(action: open) {
            Image(systemName: "chevron.forward")
                .fontWeight(.semibold)
        }
        // It looks as the system back button beside it does, which takes no tint of the app.
        .tint(.primary)
        .disabled(page == nil)
        .accessibilityLabel(page.map { L("Forward, \($0.backTitle(in: model.library))") } ?? L("Forward"))
        .accessibilityIdentifier("page-forward")
    }

    private func open() {
        guard let page else { return }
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
