import UIKit

/// Where the parts of a cross-tab Back stand while the page has moved this far, as the system pop shows them.
struct BackSlideLook: Equatable {
    /// The way that the page below makes, as a share of the width. iOS moves it less than the page on top.
    static let belowShare: CGFloat = 0.3

    /// The offset of the page that leaves.
    let page: CGFloat
    /// The offset of the page below.
    let below: CGFloat
    /// The strength of the dimming and of the edge shadow: full at the start, none at the end.
    let shade: CGFloat

    init(distance: CGFloat, width: CGFloat, reduceMotion: Bool) {
        let progress = width > 0 ? min(1, max(0, distance / width)) : 0
        page = width * progress
        below = reduceMotion ? 0 : -width * Self.belowShare * (1 - progress)
        shade = 1 - progress
    }
}

/// The two pages of a cross-tab Back, over the tab that shows. The page that leaves is whole, from the top edge of
/// the screen to the bottom edge. The bars, the timeline and the mini player lie above this view and stay, as the
/// tab bar does in a system pop.
final class BackSlideView: UIView {
    /// The blur of the shadow at the edge of the page that leaves.
    private static let shadowRadius: CGFloat = 10
    private static let shadowOpacity: Float = 0.25

    /// The page that leaves, with its shadow.
    let page = UIView()
    private let shadow = UIView()
    private let dimming = UIView()
    private let reduceMotion: Bool
    /// A picture of the previous tab, in this view. Without one, `below` is the live page of the tab.
    private let picture: UIView?
    /// The page that comes into view.
    private weak var below: UIView?

    init(leaving snapshot: UIView, previous picture: UIView?, reduceMotion: Bool) {
        self.picture = picture
        self.reduceMotion = reduceMotion
        below = picture
        super.init(frame: CGRect(origin: .zero, size: snapshot.bounds.size))
        accessibilityElementsHidden = true
        // A touch during the settling animation must reach the page below.
        isUserInteractionEnabled = false
        if let picture { addSubview(picture) }
        dimming.frame = bounds
        dimming.backgroundColor = UIColor { @Sendable traits in
            .black.withAlphaComponent(
                traits.userInterfaceStyle == .dark ? Layout.backDimmingDark : Layout.backDimming)
        }
        addSubview(dimming)
        page.frame = bounds
        shadow.frame = bounds
        shadow.layer.shadowOpacity = Self.shadowOpacity
        shadow.layer.shadowRadius = Self.shadowRadius
        shadow.layer.shadowOffset = .zero
        // The path passes the screen at the top and at the bottom, so the shadow keeps its strength there.
        shadow.layer.shadowPath = CGPath(rect: bounds.insetBy(dx: 0, dy: -2 * Self.shadowRadius), transform: nil)
        page.addSubview(shadow)
        page.addSubview(snapshot)
        addSubview(page)
        show(at: 0)
    }

    required init?(coder: NSCoder) { nil }

    /// Takes the live page of a tab that already changed as the page below.
    func reveal(_ livePage: UIView?) {
        below = livePage
        show(at: 0)
    }

    func show(at distance: CGFloat) {
        let look = BackSlideLook(distance: distance, width: bounds.width, reduceMotion: reduceMotion)
        page.transform = CGAffineTransform(translationX: look.page, y: 0)
        below?.transform = CGAffineTransform(translationX: look.below, y: 0)
        dimming.alpha = look.shade
        shadow.alpha = look.shade
    }

    /// A cross-fade from one page to the other needs no depth.
    func clearShade() {
        dimming.alpha = 0
        shadow.alpha = 0
    }

    /// The end of a Back with Reduce Motion: the page goes where it stands.
    func fade() {
        clearShade()
        page.alpha = 0
    }

    /// Leaves the page below as it was: the live page is in use, and the picture serves a later Back.
    func remove() {
        below?.layer.removeAllAnimations()
        below?.transform = .identity
        picture?.removeFromSuperview()
        removeFromSuperview()
    }
}
