import SwiftUI

/// The long-press menu of a link: the actions of a person or of one recording, album or work.
enum LinkMenu {
    case person(String)
    case item(ItemMenu)
}

/// A person page needs decoded local pixels before the system starts its push transition. Only the tap decodes
/// them: a row that decodes the page picture ahead holds tens of megabytes for each person.
struct PersonPageLink<Label: View>: View {
    struct Accessibility {
        var label: String
        var value: String
        var identifier: String
    }

    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let page: Page
    var disclosure = true
    /// Metadata belongs to the actionable button, so a line exposes no separate accessibility container.
    var accessibility: Accessibility?
    /// What a long press shows. A list row takes a context menu on the row instead. A grid row or a Favourites work
    /// row holds several links, and a row menu would act on the first one, so each link is a menu of its own.
    var menu: LinkMenu?
    @ViewBuilder let label: Label
    @State private var opening = false

    var body: some View {
        if let accessibility {
            control
                .accessibilityLabel(accessibility.label)
                .accessibilityValue(accessibility.value)
                .accessibilityIdentifier(accessibility.identifier)
        } else {
            control
        }
    }

    @ViewBuilder private var control: some View {
        switch menu {
        case .person(let name):
            let actions = PersonActions(name: name, order: model.recordingOrder)
            if actions.actions.isEmpty {
                button
            } else {
                menuControl { PersonActionButtons(actions: actions) }
            }
        case .item(let item):
            menuControl { ItemMenuItems(menu: item) }
        case nil:
            button
        }
    }

    private var button: some View {
        Button(action: open) { content }
            .buttonStyle(.plain)
    }

    private func menuControl(@ViewBuilder items: () -> some View) -> some View {
        Menu {
            items()
        } label: {
            content
        } primaryAction: {
            open()
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
    }

    private var content: some View {
        Group {
            if disclosure {
                DisclosureRow { label }
            } else {
                label
            }
        }
        .contentShape(.rect)
    }

    private func open() {
        guard !opening else { return }
        opening = true
        let place = navigator.selection
        let stack = navigator.pages(in: place)
        Task {
            await model.preparePortrait(for: page)
            opening = false
            guard navigator.selection == place, navigator.pages(in: place) == stack else { return }
            navigator.open(page, in: place)
        }
    }
}
