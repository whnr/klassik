import SwiftUI
import UIKit

/// The one link style of the app (specimen `.link`). Every text drawn as a link takes it, and no view sets its own
/// link colour or underline. A link carries the tint. Increase Contrast adds an underline in the link's own colour.
struct LinkStyle {
    let tint: Color
    let underline: Bool

    init(tint: Color = Palette.tint.color, contrast: ColorSchemeContrast) {
        self.tint = tint
        underline = contrast == .increased
    }

    /// `text` as a link to `url`. Without a URL the text only looks like a link, for a view that takes the tap.
    func link(_ text: AttributedString, to url: URL?) -> AttributedString {
        var shown = text
        shown.link = url
        shown.foregroundColor = tint
        if underline { shown.underlineStyle = Text.LineStyle.single }
        return shown
    }

    /// The attributes of a link in UIKit text.
    static func attributes(tint: UIColor, contrast: ColorSchemeContrast) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: tint]
        if contrast == .increased { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return attributes
    }
}

extension View {
    /// Draws the text of this view, such as a button label, in the one link style.
    func linkStyle() -> some View { modifier(LinkStyleModifier()) }
}

private struct LinkStyleModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .foregroundStyle(Palette.tint)
            .underline(contrast == .increased)
    }
}
