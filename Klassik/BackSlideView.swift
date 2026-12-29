import UIKit

/// Where the parts of a cross-tab Back stand while the page has moved this far, as the system pop shows them.
///
/// No API gives the numbers of the system pop. The walk of run 52289880890 (iPhone simulator, iOS 27, light look)
/// caught a system push at its last point, in its picture `00s-first-composer-ax5`. The picture gives the way of the
/// page below (363 of 1206 pixels), its dimming (a white of 255 shows as 230), the shadow, and the round corners.
struct BackSlideLook: Equatable {
    /// The way that the page below makes, as a share of the width. iOS moves it less than the page on top.
    static let belowShare: CGFloat = 0.3
    static let dimming: CGFloat = 0.1
    /// An estimate: no picture shows a system pop in the dark look. The simulator dims the page below a sheet 2.4 times
    /// as much there as in the light look. The walk picture `15m-system-pop-half-way-left-dark` gives the measure.
    static let dimmingDark: CGFloat = 0.24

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
    /// The shadow around the page that leaves, from the same picture as the look.
    private static let shadowRadius: CGFloat = 10
    private static let shadowOpacity: Float = 0.04

    /// The page that leaves, with its shadow.
    let page = UIView()
    /// The page that leaves, at its place. With Reduce Motion a cancelled Back fades it in.
    let returning: UIView?
    private let shadow = UIView()
    private let dimming = UIView()
    private let reduceMotion: Bool
    /// A picture of the previous tab, in this view. Without one, `below` is the live page of the tab.
    private let picture: UIView?
    /// The page that comes into view.
    private weak var below: UIView?
    /// The place of a live page. A layout pass during the slide can move a view that has a transform.
    private var belowCenter: CGPoint?

    /// `returning` is a second picture of the page that leaves. Only a drag with Reduce Motion needs it.
    init(
        leaving snapshot: UIView, returning: UIView? = nil, previous picture: UIView?, corner: CGFloat,
        reduceMotion: Bool
    ) {
        self.picture = picture
        self.returning = returning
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
                traits.userInterfaceStyle == .dark ? BackSlideLook.dimmingDark : BackSlideLook.dimming)
        }
        addSubview(dimming)
        page.frame = bounds
        shadow.frame = bounds
        shadow.layer.shadowOpacity = Self.shadowOpacity
        shadow.layer.shadowRadius = Self.shadowRadius
        shadow.layer.shadowOffset = .zero
        shadow.layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: corner).cgPath
        snapshot.layer.cornerRadius = corner
        snapshot.layer.cornerCurve = .continuous
        snapshot.layer.masksToBounds = true
        page.addSubview(shadow)
        page.addSubview(snapshot)
        addSubview(page)
        if let returning {
            returning.alpha = 0
            addSubview(returning)
        }
        show(at: 0)
    }

    required init?(coder: NSCoder) { nil }

    /// Takes the live page of a tab that already changed as the page below.
    func reveal(_ livePage: UIView?) {
        below = livePage
        belowCenter = livePage?.center
        show(at: 0)
    }

    /// Only the page that stays can take the focus of VoiceOver. A live page below stays when the Back completes.
    func focusBelow(_ stays: Bool) {
        below?.accessibilityElementsHidden = !stays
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

    /// The end of a Back with Reduce Motion: the page goes where it stands, or it comes back at its place.
    func fade(completes: Bool) {
        if completes {
            clearShade()
            page.alpha = 0
        } else {
            returning?.alpha = 1
        }
    }

    /// Leaves the page below as it was: the live page is in use, and the picture serves a later Back.
    func remove() {
        below?.layer.removeAllAnimations()
        below?.transform = .identity
        if let belowCenter { below?.center = belowCenter }
        focusBelow(true)
        picture?.removeFromSuperview()
        removeFromSuperview()
    }
}
