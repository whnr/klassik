import SwiftUI

/// A press dims the label and nothing else: no glass, no scale, no row highlight.
struct FlatPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
