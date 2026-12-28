import SwiftUI

/// The name of the favourite action. On a favourite it takes the favourite away.
enum FavouriteAction {
    static func title(isSet: Bool) -> String { isSet ? L("Unfavourite") : L("Favourite") }
}

extension RecordingOrder {
    /// A favourite changes its mark and its place in the list at once, with no animation. The server call follows.
    func toggleAtOnce(_ target: FavouriteTarget) {
        guard let confirm = withoutAnimation({ begin(target) }) else { return }
        Task { await confirm() }
    }
}
