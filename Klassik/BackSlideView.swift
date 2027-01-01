import UIKit

/// Where the parts of a cross-tab Back stand while the page has moved this far, as the system pop shows them.
///
/// No API gives the numbers of the system pop. The walk of run 52289880890 (iPhone simulator, iOS 27, light look)
/// caught a system push at its last point, in its picture `00s-first-composer-ax5`. The picture gives the way of the
/// page below (363 of 1206 pixels), its dimming (a white of 255 shows as 230), the shadow, and the round corners.
struct BackSlideLook: Equatable {
    /// The way that the page below makes, as a share of the width. iOS moves it less than the page on top.
    static let belowShare: CGFloat = 0.3
    /// Run 52436608301 measures full system pop dimming of 0.09965 in light and 0.09344 in dark.
    static let dimming: CGFloat = 0.1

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

/// The page below the outgoing picture: a valid cached picture or the selected live host.
enum BackSlideDestination {
    case picture(UIView)
    case liveHost(UIView?, bar: UIView?)
}

/// The two pages of a cross-tab Back, over the tab that shows. The page that leaves is whole, from the top edge of
/// the screen to the bottom edge. The navigation bar stays above the pictures. The tab bar, timeline and mini
/// player stay above the slide.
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
    private let picture: UIView?
    private weak var liveHost: UIView?
    private var hostWasHidden = false
    private weak var liveBar: UIView?
    private var barMask: CALayer?

    /// `returning` is a second picture of the page that leaves. Only a drag with Reduce Motion needs it.
    init(
        leaving snapshot: UIView, returning: UIView? = nil, previous: BackSlideDestination, bar: UIView?,
        corner: CGFloat, reduceMotion: Bool
    ) {
        switch previous {
        case .picture(let picture):
            self.picture = picture
        case .liveHost(let host, let destinationBar):
            picture = nil
            liveHost = host
            hostWasHidden = host?.accessibilityElementsHidden ?? false
            if bar != nil {
                liveBar = destinationBar
                barMask = destinationBar?.layer.mask
            }
        }
        self.returning = returning
        self.reduceMotion = reduceMotion
        super.init(frame: CGRect(origin: .zero, size: snapshot.bounds.size))
        accessibilityElementsHidden = true
        // A touch during the settling animation must reach the page below.
        isUserInteractionEnabled = false
        if let picture {
            backgroundColor = Palette.backgroundPage.uiColor
            picture.frame = bounds
            addSubview(picture)
        }
        dimming.frame = bounds
        dimming.backgroundColor = .black.withAlphaComponent(BackSlideLook.dimming)
        addSubview(dimming)
        page.frame = bounds
        shadow.frame = bounds
        shadow.layer.shadowOpacity = Self.shadowOpacity
        shadow.layer.shadowRadius = Self.shadowRadius
        shadow.layer.shadowOffset = .zero
        shadow.layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: corner).cgPath
        snapshot.frame = bounds
        snapshot.layer.cornerRadius = corner
        snapshot.layer.cornerCurve = .continuous
        snapshot.layer.masksToBounds = true
        page.addSubview(shadow)
        page.addSubview(snapshot)
        addSubview(page)
        if let returning {
            returning.frame = bounds
            returning.alpha = 0
            addSubview(returning)
        }
        // A live destination can take VoiceOver focus only when the Back completes.
        liveHost?.accessibilityElementsHidden = true
        // The stationary picture holds the controls. Keep the live bar in layout while hiding its drawing.
        liveBar?.layer.mask = CALayer()
        if let bar { addSubview(bar) }
        show(at: 0)
    }

    required init?(coder: NSCoder) { nil }

    func restoreLiveHost() {
        liveHost?.accessibilityElementsHidden = hostWasHidden
        liveHost = nil
    }

    func restoreLiveBar() {
        liveBar?.layer.mask = barMask
        liveBar = nil
    }

    func show(at distance: CGFloat) {
        let look = BackSlideLook(distance: distance, width: bounds.width, reduceMotion: reduceMotion)
        page.transform = CGAffineTransform(translationX: look.page, y: 0)
        // UIKit still lays out a live host. Only a picture can move independently of that layout.
        picture?.transform = CGAffineTransform(translationX: look.below, y: 0)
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
        picture?.layer.removeAllAnimations()
        picture?.transform = .identity
        restoreLiveHost()
        restoreLiveBar()
        picture?.removeFromSuperview()
        removeFromSuperview()
    }
}
