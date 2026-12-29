import SwiftUI

/// The actions of a row that stands for a composer or performer: Favourite only. The action is
/// fixed: the Swipe Actions setting orders the actions of recordings, and a person has no other. A person without a
/// server ID has no action.
@MainActor struct PersonActions {
    let name: String
    let order: RecordingOrder

    var actions: [SwipeAction] { order.target(person: name) == nil ? [] : [.favourite] }
    var isSet: Bool { order.isFavourite(person: name) }

    func title(of action: SwipeAction) -> String {
        action == .favourite ? FavouriteAction.title(isSet: isSet) : action.title
    }

    func run(_ action: SwipeAction) {
        if action == .favourite, let target = order.target(person: name) { order.toggleAtOnce(target) }
    }
}

/// Puts the person actions on the leading swipe and in the long-press menu of a list row.
private struct PersonRowActions: ViewModifier {
    @Environment(AppModel.self) private var model
    let name: String

    func body(content: Content) -> some View {
        let actions = PersonActions(name: name, order: model.recordingOrder)
        content
            .swipeActions(edge: .leading) {
                PersonActionButtons(actions: actions, tint: Palette.swipeFavourite.color)
            }
            .contextMenu { PersonActionButtons(actions: actions) }
    }
}

/// One button for each person action, in a swipe or a menu.
struct PersonActionButtons: View {
    let actions: PersonActions
    var tint: Color?

    var body: some View {
        ForEach(actions.actions) { action in
            let button = Button {
                actions.run(action)
            } label: {
                Label {
                    Text(actions.title(of: action))
                } icon: {
                    Image(uiImage: FermataShape.icon)
                }
            }
            .accessibilityIdentifier("favourite-action")
            .accessibilityValue(actions.isSet ? "Favourite" : "Not a favourite")
            if let tint {
                button.tint(tint)
            } else {
                button
            }
        }
    }
}

extension View {
    /// `name` is nil for a row that stands for no person; such a row keeps no actions.
    @ViewBuilder func personActions(_ name: String?) -> some View {
        if let name {
            modifier(PersonRowActions(name: name))
        } else {
            self
        }
    }
}
