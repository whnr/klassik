import SwiftUI

/// The one arrow of everything that opens, `ICON.chevron` of the specimen. A row that places its arrow itself, or
/// turns it, draws this one.
struct DisclosureArrow: View {
    static var image: Image { Image(systemName: "chevron.right") }

    static var inline: Text {
        Text(image)
            .font(.system(.footnote, weight: .semibold))
            .foregroundStyle(Palette.textTertiary)
    }

    var body: some View {
        Self.image
            .typeStyle(.footnote)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.textTertiary)
    }
}
