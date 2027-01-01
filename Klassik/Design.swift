import CoreText
import SwiftUI
import UIKit

extension Palette {
    /// The colour for UIKit, which follows the appearance and the contrast setting as the colour set does.
    var uiColor: UIColor { UIColor(named: assetName()) ?? .label }
}

/// The faces that the app bundles.
enum BundledFonts {
    static let files = ["Wittgenstein-Medium"]

    /// Makes the faces known to the process. The app calls this before it draws the first view,
    /// because the navigation bar takes its title font once.
    static func register() {
        for file in files {
            guard let url = Bundle.main.url(forResource: file, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

extension TypeStyle {
    /// The font at a size that Dynamic Type has scaled already.
    func font(size: CGFloat) -> Font {
        if let face { .custom(face, fixedSize: size) } else { .system(size: size, weight: weight) }
    }
}

private struct TypeStyleModifier: ViewModifier {
    private let style: TypeStyle
    @ScaledMetric private var size: CGFloat

    init(style: TypeStyle) {
        self.style = style
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.textStyle)
    }

    func body(content: Content) -> some View {
        content
            .font(style.font(size: size))
            .lineHeight(style.face == nil ? nil : .exact(points: size * style.lineHeight))
    }
}

/// An explicit foreground style does not dim in a disabled row, so the disabled colour stands in.
private struct InkModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.foregroundStyle(
            isEnabled ? Palette.textPrimary : Palette.textTertiary,
            isEnabled ? Palette.textSecondary : Palette.textTertiary,
            Palette.textTertiary)
    }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let motion: Motion
    let value: Value

    func body(content: Content) -> some View {
        content.animation(motion.animation(reduceMotion: reduceMotion), value: value)
    }
}

extension View {
    /// Sets a text style. Its size follows Dynamic Type without an upper limit.
    func typeStyle(_ style: TypeStyle) -> some View {
        modifier(TypeStyleModifier(style: style))
    }

    /// Animates the changes of a value. Reduce Motion gets a short cross-fade.
    func motion(_ motion: Motion, value: some Equatable) -> some View {
        modifier(MotionModifier(motion: motion, value: value))
    }

    /// Takes the height of every wrapped line. A list row can offer less height than the lines need, and text then
    /// cuts itself to fewer lines with an ellipsis. The specimen shortens no title or name. It goes outside a
    /// minimum-height frame, because that frame answers a short offer with its minimum.
    func keepsEveryLine() -> some View {
        fixedSize(horizontal: false, vertical: true)
    }

    /// Sets ink for text, and the two quieter text colours for the levels below it.
    /// A button must not get it: a foreground style replaces the tint of a button.
    func ink() -> some View {
        modifier(InkModifier())
    }

    /// Puts an inset list on Klassik's grounds.
    func grounds() -> some View {
        scrollContentBackground(.hidden)
            .background(Palette.backgroundGrouped)
    }
}

extension ScaledMetric where Value == CGFloat {
    /// A gap that grows with Dynamic Type.
    init(space: Space, relativeTo textStyle: Font.TextStyle = .body) {
        self.init(wrappedValue: space.points, relativeTo: textStyle)
    }
}

/// The plain list of a content page: rows and hairlines on the paper ground, no cards.
/// Every row takes the specimen row insets. A row that sets its own insets keeps them.
struct PageList<Content: View>: View {
    @Environment(\.pageHeading) private var heading
    @Environment(\.playerWash) private var wash
    @Environment(\.washOwner) private var washOwner
    private let content: Content
    private let ground: Palette

    init(ground: Palette = .backgroundPage, @ViewBuilder content: () -> Content) {
        self.ground = ground
        self.content = content()
    }

    var body: some View {
        List {
            PageHeading(title: heading, plain: true)
            content
                .listRowBackground(Color.clear)
                .listSectionSeparator(.hidden)
                .pageRow()
        }
        .listStyle(.plain)
        .listSectionSeparator(.hidden)
        // The specimen gaps are the whole distance between two lines. A system minimum would add to them.
        .environment(\.defaultMinListRowHeight, 0)
        .environment(\.defaultMinListHeaderHeight, 0)
        .environment(\.isPageList, true)
        .scrollContentBackground(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            wash?.scroll.report(offset, from: washOwner)
        }
        .pageContentPosition()
        // The player draws its wash behind the list, so the list keeps a clear ground and reports its scroll.
        .background(wash == nil ? AnyShapeStyle(ground) : AnyShapeStyle(.clear))
    }
}

/// The inset grouped list of Settings and sheets, on Klassik's grounds.
/// The system gives a list its own colours, and each row its own ground.
struct GroupedPageList<Content: View>: View {
    @Environment(\.pageHeading) private var heading
    @ViewBuilder let content: Content

    var body: some View {
        List {
            PageHeading(title: heading, plain: false)
            content.listRowBackground(Palette.backgroundRow.color)
        }
        .grounds()
        // The heading row sets the gap under the bar, as on a plain page. A grouped list adds its own above it.
        .contentMargins(.top, 0, for: .scrollContent)
    }
}

/// A `Form` on Klassik's grounds.
struct PageForm<Content: View>: View {
    @Environment(\.pageHeading) private var heading
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            PageHeading(title: heading, plain: false)
            content.listRowBackground(Palette.backgroundRow.color)
        }
        .grounds()
        // The heading row sets the gap under the bar, as on a plain page. A grouped list adds its own above it.
        .contentMargins(.top, 0, for: .scrollContent)
    }
}

/// The head of a sheet under the system grabber: a leading title and a plain Done in the tint.
struct SheetHead: View {
    let title: String
    let done: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Accessibility text gives the title its own line, as `SheetFrame` does.
    private var layout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: Layout.sheetHeadGap))
            : AnyLayout(HStackLayout(spacing: Layout.sheetHeadGap))
    }

    var body: some View {
        layout {
            Text(title)
                .typeStyle(.headline)
                .foregroundStyle(Palette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("sheet-title")
            Button("Done", action: done)
                .typeStyle(.body)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("sheet-done")
        }
        .padding(.top, Layout.sheetGrabberTop + Layout.sheetGrabberHeight + Layout.sheetHeadTop)
        .padding(.bottom, Layout.sheetHeadBottom)
        .padding(.horizontal, Layout.sheetHeadInset)
    }
}

/// A label with its title in ink. The icon keeps the tint, which `ink()` on a whole label replaces.
struct InkLabel: View {
    let title: String
    let systemImage: String

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        Label {
            // A title is a catalog key, so a computed one translates too. The system label colour matches the
            // switch and picker rows of the same list; Palette ink is dimmer in dark mode.
            Text(LocalizedStringKey(title)).foregroundStyle(.primary)
        } icon: {
            Image(systemName: systemImage)
        }
    }
}

/// The heading of a section on a content page, in sentence case. Settings keep the system header.
/// A content page sets it as the first row of its section, not as the section header: a plain list adds padding of
/// its own above a header and pins the header while the page scrolls, and the specimen has neither.
struct SectionHeading: View {
    @Environment(\.isPageList) private var isPageList
    private let title: Text
    private let kind: Kind

    private enum Kind {
        case plain, link
    }

    init(_ title: String) {
        self.title = Text(LocalizedStringKey(title))
        kind = .plain
    }

    init(linkTitle: String) {
        title = Text(verbatim: linkTitle.withoutTrailingSpaces)
        kind = .link
    }

    var body: some View {
        label
            .accessibilityIdentifier("section-heading")
            .pageSectionHeader(isPageList)
    }

    /// The drawn text without page edges. `SectionHeadingLink` draws it in its button.
    var label: some View {
        Label(title: title, kind: kind)
    }

    private struct Label: View {
        let title: Text
        let kind: Kind
        @ScaledMetric(relativeTo: Layout.sectionHeading.textStyle) private var headingSize = Layout.sectionHeading.size
        @ScaledMetric(relativeTo: TypeStyle.footnote.textStyle) private var arrowSize = TypeStyle.footnote.size

        var body: some View {
            text
                .typeStyle(Layout.sectionHeading)
                .foregroundStyle(Palette.textPrimary)
                .textCase(nil)
                .multilineTextAlignment(.leading)
                .keepsEveryLine()
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        private var text: Text {
            switch kind {
            case .plain: title
            case .link: linkedText
            }
        }

        private var linkedText: Text {
            let headingFont =
                Layout.sectionHeading.face.flatMap { UIFont(name: $0, size: headingSize) }
                ?? .systemFont(ofSize: headingSize, weight: .medium)
            let arrowFont = UIFont.systemFont(ofSize: arrowSize)
            // An inline attachment shares the text baseline. Align the centres of their cap heights.
            let arrow = DisclosureArrow.inline(size: arrowSize)
                .baselineOffset((headingFont.capHeight - arrowFont.capHeight) / 2)
            // The nonbreaking space keeps the arrow with the last word. Its advance follows the specimen gap.
            let space = "\u{00A0}"
            let advance = (space as NSString).size(withAttributes: [.font: headingFont]).width
            let gap = Text(verbatim: space).tracking(headingSize * Layout.sectionHeadingArrowGap - advance)
            return Text("\(title)\(gap)\(arrow)")
        }
    }
}

/// A heading that opens a page, as the Library rows and the works of an album show it.
/// The button alone speaks: label and traits sit on it, and the drawn text and arrow are always hidden. When the text
/// inside the button had its own label, iOS gave some headings no activation point after Edit Library closed.
struct SectionHeadingLink: View {
    let title: String
    let identifier: String
    var insets = EdgeInsets()
    /// Nil while the heading opens nothing. It then has no button, looks the same, and its parent speaks for it.
    let action: (() -> Void)?

    var body: some View {
        // The looks are equal, so a crossfade between them would only dim the heading.
        if let action {
            Button(action: action) { drawing }
                .buttonStyle(.plain)
                .accessibilityLabel(title.withoutTrailingSpaces)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(identifier)
                .transition(.identity)
        } else {
            drawing.transition(.identity)
        }
    }

    private var drawing: some View {
        SectionHeading(linkTitle: title).label
            .padding(insets)
            .contentShape(.rect)
            .accessibilityHidden(true)
    }
}

extension String {
    fileprivate var withoutTrailingSpaces: String {
        String(dropLast(reversed().prefix(while: \.isWhitespace).count))
    }
}

/// The heading scrolls as content, so UIKit cannot collapse it before it crosses the soft edge.
private struct PageHeading: View {
    @Environment(\.pageHeadingBottom) private var bottom
    let title: String
    @Environment(\.pageFavourite) private var favourite
    /// A plain list sets the heading as the specimen does: close under the back arrow.
    let plain: Bool

    var body: some View {
        if !title.isEmpty {
            Group {
                if let favourite {
                    FavouriteTitle(title: title, isSet: favourite.isSet, action: favourite.action)
                        .accessibilityIdentifier(favourite.identifier)
                } else {
                    Text(title).accessibilityIdentifier("page-heading")
                }
            }
            .typeStyle(Layout.pageTitle)
            .foregroundStyle(Palette.textPrimary)
            .multilineTextAlignment(.leading)
            .keepsEveryLine()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .modifier(HeadingInsets(plain: plain, bottom: bottom))
        }
    }
}

/// Every page title has the specimen gaps above and below. A grouped list keeps the
/// system side insets and takes only the vertical gaps.
private struct HeadingInsets: ViewModifier {
    let plain: Bool
    let bottom: CGFloat

    func body(content: Content) -> some View {
        if plain {
            content.listRowInsets(
                Layout.edges(side: .standard, timeline: false, top: Layout.headTop, bottom: bottom))
        } else {
            content
                .listRowInsets(.top, Layout.headTop)
                .listRowInsets(.bottom, bottom)
        }
    }
}

extension View {
    /// The navigation name supplies Back and VoiceOver; the list draws the visible heading.
    func pageTitle(_ title: String) -> some View {
        environment(\.pageHeading, title)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct FavouriteHeading {
    var isSet: Bool
    var action: @MainActor () -> Void
    var identifier: String
}

extension EnvironmentValues {
    @Entry var pageFavourite: FavouriteHeading? = nil
    @Entry var pageHeading = ""
    /// The gap under the page title. A page with meta lines under its title sets the specimen gap to them.
    @Entry var pageHeadingBottom = Layout.headBottom
    /// True inside `PageList`. A grouped list keeps the system insets of its headers.
    @Entry var isPageList = false
    /// A parent moves this page as one unit, so nested padding keeps its centred width.
    @Entry var pageContentPositioned = false
}

extension Layout {
    /// Stable insets avoid independent UIKit row updates when playback starts or ends.
    static func contentShift(side: TimelineSide, timeline: Bool) -> CGFloat {
        let insets = sideInsets(timelineOnLeft: timeline ? side == .left : nil)
        return (insets.left - insets.right) / 2
    }

    /// The list transform also moves its indicator; this inset keeps it beside the timeline.
    static func shiftedIndicatorInset(side: TimelineSide, timeline: Bool) -> CGFloat {
        let beside = timeline && side == .right ? Measure.timeline : 0
        return beside + contentShift(side: side, timeline: timeline)
    }

    /// The page insets for a timeline on `side`, or for no timeline. Each content page uses them.
    /// Settings and sheets keep the system insets.
    static func edges(side: TimelineSide, timeline: Bool, top: CGFloat = 0, bottom: CGFloat = 0) -> EdgeInsets {
        let insets = sideInsets(timelineOnLeft: timeline ? side == .left : nil)
        return EdgeInsets(top: top, leading: insets.left, bottom: bottom, trailing: insets.right)
    }
}

extension HorizontalAlignment {
    private enum HairlineStart: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.leading] }
    }

    /// The page row sets the system separator guide outside the row content, so a guide of the content would lose.
    /// A row names another start through this guide, and the page row reads it.
    fileprivate static let hairlineStart = HorizontalAlignment(HairlineStart.self)
}

/// Keeps list row insets fixed. The page transform accounts for the timeline side.
/// The hairline spans the content, from the leading to the trailing page edge, as in the specimen. A row moves its
/// start with `hairlineStart(_:)`.
private struct PageEdges: ViewModifier {
    let top: CGFloat
    let bottom: CGFloat

    func body(content: Content) -> some View {
        content
            .listRowInsets(Layout.edges(side: .standard, timeline: false, top: top, bottom: bottom))
            .alignmentGuide(.listRowSeparatorLeading) { $0[explicit: .hairlineStart] ?? 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
    }
}

/// The page edges of the timeline side without a list row, such as a scrolling row of chips.
private struct PagePadding: ViewModifier {
    @AppStorage(Setting.timelineSide.rawValue) private var side = TimelineSide.standard
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.pageContentPositioned) private var positioned
    private var timeline: Bool { !positioned && model?.showsTimeline == true }

    func body(content: Content) -> some View {
        let insets = Layout.edges(side: side, timeline: timeline)
        content
            .padding(.leading, insets.leading)
            .padding(.trailing, insets.trailing)
    }
}

/// Moves the whole list with one transform. UIKit keeps every row's layout and text width unchanged.
private struct PageContentPosition: ViewModifier {
    @AppStorage(Setting.timelineSide.rawValue) private var side = TimelineSide.standard
    @Environment(AppModel.self) private var model: AppModel?

    func body(content: Content) -> some View {
        let timeline = model?.showsTimeline == true
        content
            .environment(\.pageContentPositioned, true)
            .contentMargins(
                .trailing, Layout.shiftedIndicatorInset(side: side, timeline: timeline), for: .scrollIndicators
            )
            .scrollClipDisabled()
            .offset(x: Layout.contentShift(side: side, timeline: timeline))
    }
}

extension View {
    func pageContentPosition() -> some View {
        modifier(PageContentPosition())
    }

    /// The row insets of a content page.
    func pageEdges(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        modifier(PageEdges(top: top, bottom: bottom))
    }

    /// The insets of a row of a content page.
    func pageRow() -> some View {
        pageEdges(top: Layout.rowPadding, bottom: Layout.rowPadding)
    }

    /// A hairline runs only between two list items. The system draws the line between two rows as the
    /// bottom edge of the upper row, and a hidden edge on either row removes it. So only the outer edges hide.
    func itemSeparator(first: Bool, last: Bool) -> some View {
        listRowSeparator(first ? .hidden : .automatic, edges: .top)
            .listRowSeparator(last ? .hidden : .visible, edges: .bottom)
    }

    /// The start of the hairline under a page row, from the leading page edge.
    func hairlineStart(_ start: CGFloat) -> some View {
        alignmentGuide(.hairlineStart) { _ in start }
    }

    /// The row of a section heading on a content page. A grouped list keeps the system insets.
    @ViewBuilder func pageSectionHeader(_ isPageList: Bool, top: CGFloat = Layout.sectionTop) -> some View {
        if isPageList {
            pageEdges(top: top, bottom: Layout.sectionHeadBottom)
                .accessibilityAddTraits(.isHeader)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        } else {
            self
        }
    }

    /// Leading and trailing page edges as padding.
    func pagePadding() -> some View {
        modifier(PagePadding())
    }
}

extension View {
    /// The tint ground of a row that holds what plays, as the recording rows of a work page show it.
    /// The tint runs the full screen width, past the page edges (specimen `.row.playing`).
    func playingRow(_ isPlaying: Bool) -> some View {
        listRowBackground(isPlaying ? Palette.tint.color.opacity(0.12) : Color.clear)
    }
}
