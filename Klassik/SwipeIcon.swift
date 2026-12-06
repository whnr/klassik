import SwiftUI
import UIKit

/// The icons of the swipe actions, all in one frame. iOS sizes each swipe pill to its widest content and gives no
/// width setting. An icon frame wider than every title makes the icon that widest content, so every pill on both
/// edges has one width (the specimen tokens page, SWIPE).
@MainActor enum SwipeIcon {
    /// Every title that a swipe action can show.
    static var titles: [String] {
        [
            L("Play Next"), L("Add to Queue"), L("Download"), L("Download Again"), L("Remove Download"),
            L("Cancel Download"), FavouriteAction.title(isSet: false), FavouriteAction.title(isSet: true),
        ]
    }

    /// The system draws the title in its own font, a step smaller than this one. Measuring one step larger keeps
    /// the frame wider than every title.
    static func titleFont(traits: UITraitCollection) -> UIFont {
        UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
    }

    static func frameWidth(traits: UITraitCollection) -> CGFloat {
        let category = traits.preferredContentSizeCategory
        if let width = widths[category] { return width }
        let font = titleFont(traits: traits)
        let width = ceil(titles.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0)
        widths[category] = width
        return width
    }

    /// The frame grows with the text only up to the largest size below the accessibility sizes. Above it a frame
    /// for the longest title leaves no room for two pills on one edge.
    static func traits(_ typeSize: DynamicTypeSize) -> UITraitCollection {
        let category = UIContentSizeCategory(min(typeSize, .xxxLarge))
        return UITraitCollection(preferredContentSizeCategory: category)
    }

    /// The app language does not change while the app runs, so the text size alone keys a width.
    private static var widths: [UIContentSizeCategory: CGFloat] = [:]

    /// A symbol at the size of the fermata, in the middle of the frame.
    static func symbol(_ name: String, width: CGFloat) -> UIImage {
        let configuration = UIImage.SymbolConfiguration(pointSize: TypeStyle.title3.size)
        let glyph = UIImage(systemName: name, withConfiguration: configuration) ?? UIImage()
        return framed(glyph, key: name, width: width)
    }

    static func fermata(width: CGFloat) -> UIImage {
        framed(FermataShape.icon, key: "fermata", width: width)
    }

    private static var cache: [String: UIImage] = [:]

    private static func framed(_ glyph: UIImage, key: String, width: CGFloat) -> UIImage {
        let key = "\(key)|\(width)"
        if let image = cache[key] { return image }
        let size = CGSize(width: max(width, glyph.size.width), height: glyph.size.height)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let origin = CGPoint(x: (size.width - glyph.size.width) / 2, y: 0)
            glyph.withTintColor(.black, renderingMode: .alwaysOriginal).draw(at: origin)
        }
        .withRenderingMode(.alwaysTemplate)
        cache[key] = image
        return image
    }
}

/// The label of a swipe action: its title and its icon in the shared frame.
struct SwipeLabel: View {
    enum Glyph {
        case symbol(String)
        case fermata
    }

    let title: String
    let glyph: Glyph
    /// A menu lines its icons up in a column of its own, so a menu item takes the glyph without the frame.
    var framed = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let width = framed ? SwipeIcon.frameWidth(traits: SwipeIcon.traits(typeSize)) : 0
        Label {
            Text(title)
        } icon: {
            switch glyph {
            case .symbol(let name): Image(uiImage: SwipeIcon.symbol(name, width: width))
            case .fermata: Image(uiImage: SwipeIcon.fermata(width: width))
            }
        }
    }
}
