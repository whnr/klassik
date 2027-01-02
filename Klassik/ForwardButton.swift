import SwiftUI

/// The page that Forward names in the bar of one page, for as long as that page is on its stack.
///
/// iOS animates the glass of a bar when its set of items changes. A button that arrives beside a resting Back grows
/// out of the glass of Back, which scales and blurs Back. So the set must not change after Back has moved the page: a
/// covered page already holds Forward to the page above it, and a page that leaves keeps what it had.
///
/// Known fault: Forward on one of two pages only still changes the set while the page slides, and Back blurs then.
struct ForwardSlot<Page: Equatable>: Equatable {
    private var kept: Page?
    private var isCovered = false

    /// `depth` is the length of the stack up to this page, and `ahead` is the page that Back left last.
    func page(at depth: Int, in pages: [Page], ahead: Page?) -> Page? {
        if pages.count == depth { return ahead }
        // Back to this page makes the page above it the next one, so the button stays the same.
        if pages.count > depth, isCovered { return pages[depth] }
        return kept
    }

    /// The page is on top of its stack.
    mutating func rest(before ahead: Page?) {
        kept = ahead
        isCovered = false
    }

    /// Another page hides this one. Before that, a new button would show in the bar that leaves.
    mutating func cover() { isCovered = true }
}

/// Puts Back and Forward into the bar of a page. A pushed page has the back button of the system. A root has none, so
/// it gets an arrow back to the tab that it was opened from.
struct PageWay: ViewModifier {
    enum Level { case root, pushed }

    private struct Rest: Equatable { let ahead: Page? }

    @Environment(AppNavigator.self) private var navigator
    let tab: AppTab
    let level: Level
    @State private var slot = ForwardSlot<Page>()
    /// The length of the stack when a pushed page opened. The stack can hold the same page twice, so a page cannot find
    /// its place by its value.
    @State private var opened: Int?

    init(tab: AppTab, level: Level) {
        self.tab = tab
        self.level = level
    }

    func body(content: Content) -> some View {
        let pages = navigator.pages(in: tab)
        let ahead = navigator.nextPage(in: tab)
        let place = level == .root ? 0 : opened ?? pages.count
        let next = slot.page(at: place, in: pages, ahead: ahead)
        content
            .toolbar {
                if level == .root, !BarProbe.drawsItems {
                    RootBackItem(tab: tab, target: navigator.backTarget(for: tab), next: next)
                }
                if let next, !BarProbe.drawsItems {
                    ToolbarItem(placement: .topBarLeading) { ForwardButton(tab: tab, page: next) }
                }
            }
            .modifier(BarProbeItems(tab: tab, isRoot: level == .root, next: next))
            .onAppear {
                if opened == nil { opened = navigator.pages(in: tab).count }
            }
            .onChange(of: pages.count == place ? Rest(ahead: ahead) : nil, initial: true) { _, rest in
                if let rest { slot.rest(before: rest.ahead) }
            }
            .onDisappear {
                // A change of the tab hides the page on top too, and no page covers that one.
                if navigator.pages(in: tab).count != place { slot.cover() }
            }
    }
}

private struct RootBackItem: ToolbarContent {
    let tab: AppTab
    let target: AppNavigator.Origin?
    let next: Page?

    var body: some ToolbarContent {
        // The disabled Back holds Forward at its place. It is the same item as the arrow.
        if target != nil || next != nil {
            ToolbarItem(placement: .topBarLeading) { RootBackButton(tab: tab, target: target) }
        }
        if next != nil {
            // Each button has its own glass, as beside the system back button.
            ToolbarSpacer(.fixed, placement: .topBarLeading)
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
struct ForwardButton: View {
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
        .accessibilityLabel(L("Forward, \(page?.backTitle(in: model.library) ?? "")"))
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
