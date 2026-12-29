import SwiftUI

/// The one arrow of everything that opens, `ICON.chevron` of the specimen. A row that places its arrow itself, or
/// turns it, draws this one.
struct DisclosureArrow: View {
    @ScaledMetric(relativeTo: TypeStyle.footnote.textStyle) private var size = TypeStyle.footnote.size

    private static var image: Image { Image(systemName: "chevron.right") }
    private static let ink = Palette.textTertiary

    private static func font(size: CGFloat) -> Font {
        TypeStyle.footnote.font(size: size).weight(.semibold)
    }

    static func inline(size: CGFloat) -> Text {
        Text(image)
            .font(font(size: size))
            .foregroundStyle(ink)
    }

    var body: some View {
        Self.image
            .font(Self.font(size: size))
            .foregroundStyle(Self.ink)
    }
}
