import SwiftUI

/// The layout values of the specimen: insets, gaps, corners, fixed sizes and text roles.
/// Views take their numbers from here or from `Tokens.swift`; `scripts/layout_lint.py` refuses a literal.
/// The UI walk compiles this file and `Tokens.swift` too, so it measures the screens against the same values.
///
/// Each value cites its source in one line: `css: <file> <selector> | <property>[ | <literal>]`. The file is in
/// `design/specimen/`. `scripts/layout_tokens.py --check` resolves the CSS value through `tokens.css` and fails when
/// it differs from the Swift value. A `<literal>` names a number inside a value that is not one sum, such as
/// `max(min(118vw, 470px), …)`.
///
/// Where the specimen has two values for one role, both are listed, with the pages that use each.
enum Layout {
    // MARK: List pages

    /// css: list.css .list-page .fieldrow | margin-top
    static let listFindTop = Space.m.points
    /// css: list.css .list-page .fieldrow | margin-bottom
    static let listFindBottom = Space.s.points
    /// css: list.css .list-page .page-head + div > .section:first-child | margin-top
    static let listFirstGap = Space.betweenGroups.points
    /// css: list.css .list-page .face | width
    static let listFace = Measure.coverRow
    /// css: list.css .list-page span.face | font-size | 3
    static let listInitialsDivisor: CGFloat = 3
    /// The least share of a compact line that the name keeps before the count wraps under it.
    /// css: list.css .list-page .row.compact .name | flex | 60%
    static let listCompactNameShare: CGFloat = 0.6
    /// css: list.css .list-page .grid | row-gap
    static let listGridRowGap = Space.l.points
    /// css: list.css .list-page .grid | column-gap
    static let listGridColumnGap = Space.m.points
    /// css: list.css .list-page .cell | gap
    static let listCellGap = Space.s.points
    /// css: list.css .list-page .grid | grid-template-columns | 3
    static let listFaceColumns = 3
    /// css: list.css [data-type-size="AX1"] .list-page .grid | grid-template-columns | 2
    static let listFaceAccessibleColumns = 2
    /// css: list.css [data-type-size="AX3"] .list-page .grid | grid-template-columns | 1
    static let listFaceLargestColumns = 1
    /// css: list.css .list-page .grid.covers | grid-template-columns | 2
    static let listCoverColumns = 2
    /// css: list.css .list-page .cell .cover | border-top-left-radius
    static let listCoverCorner = Radius.m
    /// The gap from a grid cover to its title. The facts follow the title with no gap.
    /// css: list.css .list-page .cell .title | margin-top
    static let listCoverTitleGap = Space.xs.points
    /// css: list.css [data-type-size="AX3"] .list-page .grid | grid-template-columns | 1
    static let listCoverLargestColumns = 1
    /// css: list.css .list-page .section .row.favorite-work | padding-left
    static let listGroupIndent = Measure.coverRow + Space.m.points
    /// css: list.css .list-page .section .row.favorite-work::before | left
    static let listGroupLineStart = Measure.coverRow + Space.m.points
    /// css: list.css .list-page .empty | padding-top
    static let listEmptyPadding = Space.xl.points
    /// A subRole stands under Performers; its hairline starts at its text.
    /// css: list.css .list-page .row.value.sub | padding-left
    static let listValueIndent = Space.xxl.points

    // MARK: Page edges

    /// The content inset on both sides without a timeline. The content keeps its width with a timeline.
    /// css: specimen.css :root | --pad-left
    static let centredEdge = Space.l.points + Measure.timeline / 2
    /// The content inset on the side away from a shown timeline.
    /// css: specimen.css :root.has-timeline | --pad-left
    static let edge = Space.l.points
    /// A set member starts at twice the ordinary leading space.
    /// css: person.html "padding-left: calc(var(--space-l) * 2)" | padding-left
    static let setMemberLeading = Space.l.points * 2
    /// The content inset on the side of a shown timeline: the margin of the other side plus the timeline.
    /// css: specimen.css :root.has-timeline | --pad-right
    static let timelineEdge = Space.l.points + Measure.timeline

    /// The left and right page insets. `timelineOnLeft` is nil when no timeline shows.
    static func sideInsets(timelineOnLeft: Bool?) -> (left: CGFloat, right: CGFloat) {
        switch timelineOnLeft {
        case nil: (centredEdge, centredEdge)
        case true?: (timelineEdge, edge)
        case false?: (edge, timelineEdge)
        }
    }

    // MARK: Page heading

    /// The gap above the page title, under the back arrow.
    /// css: specimen.css .page-head | padding-top
    static let headTop = Space.l.points
    /// The gap under the page heading block, after its meta lines.
    /// css: specimen.css .page-head | padding-bottom
    static let headBottom = Space.s.points
    /// The gap from the page title to its meta lines.
    /// Two values: the frame rule gives `space-xxs`; the decided rule gives `space-inGroup` on every page.
    /// css: specimen.css .page-head .meta | margin-top
    static let metaTop = Space.inGroup.points

    // MARK: Sections

    /// The gap above a section heading.
    /// Two values: the frame rule gives `space-xl`; the decided rule gives `space-betweenSections` on every page,
    /// the grouped token sheet included.
    /// css: specimen.css .section | margin-top
    static let sectionTop = Space.betweenSections.points
    /// The gap from a section heading to its first row.
    /// Two values: the frame rule gives `space-xs`; the decided rule gives `space-inGroup` on every page.
    /// css: specimen.css .section-head | padding-bottom
    static let sectionHeadBottom = Space.inGroup.points
    /// The gap above a section footnote.
    /// Two values: `space-xs` on every page; work.html adds a margin of `space-s` above its footnote.
    /// css: specimen.css .section-foot | padding-top
    static let footTop = Space.xs.points
    /// The extra gap above the footnote under the recordings of a work page.
    /// css: work.html "margin: var(--space-s) var(--pad-right) 0 var(--pad-left)" | margin-top
    static let workFootTop = Space.s.points

    // MARK: Rows

    /// The gap above and below the content of a row.
    /// Two values: the frame rule gives `space-s`; the decided rule gives half of `space-betweenGroups` on every
    /// page.
    /// css: specimen.css .row | padding-top
    static let rowPadding = Space.betweenGroups.points / 2
    /// The gap between the parts of a row: cover, text, trailing button.
    /// css: specimen.css .row | gap
    static let rowGap = Space.m.points
    /// The gap between the lines of a row.
    /// css: specimen.css .row .main > * + * | margin-top
    static let rowLineGap = Space.inGroup.points
    /// The gap between the trailing items of a row.
    /// css: specimen.css .row .trail | gap
    static let trailGap = Space.s.points
    /// The cover of a recording row.
    /// css: specimen.css .cover | width
    static let rowCover = Measure.coverRow
    /// css: specimen.css .cover | border-top-left-radius
    static let coverCorner = Radius.s
    /// The gap above the hint of the empty Search page.
    /// css: search.html .hint | padding-top
    static let searchHintTop = Space.xl.points
    /// The gap above the line that says nothing matches.
    /// css: search.html .nomatch | padding-top
    static let searchNoMatchTop = Space.l.points
    /// The search field under the back arrow. The row stays in place; only the results scroll.
    /// css: find-row.css .fieldrow .field | height
    static let searchFieldHeight: CGFloat = 40
    /// css: find-row.css .fieldrow .field | border-top-left-radius
    static let searchFieldCorner: CGFloat = 12
    /// css: find-row.css .fieldrow .field | padding-left
    static let searchFieldLeading = Space.m.points
    /// css: find-row.css .field | padding-right
    static let searchFieldTrailing = Space.m.points
    /// The gap between the magnifier, the text and the clear button.
    /// css: find-row.css .field | gap
    static let searchFieldGap = Space.s.points
    /// css: find-row.css .field svg | width
    static let searchFieldIcon: CGFloat = 18
    /// The gap under the field row, above the results.
    /// css: find-row.css .fieldrow | padding-bottom
    static let searchRowBottom = Space.s.points
    /// The gap between the field, the Filters button and the x pill.
    /// css: find-row.css .fieldrow | gap
    static let searchRowGap = Space.s.points
    /// The Filters button and the x pill beside the field.
    /// css: find-row.css .fieldrow .roundglass | width
    static let searchButton: CGFloat = 40
    /// css: find-row.css .roundglass svg | width
    static let searchButtonIcon: CGFloat = 22
    /// css: find-row.css .fieldrow .reset svg | width
    static let searchResetIcon: CGFloat = 18
    /// The badge on Filters that counts the conditions.
    /// css: find-row.css .badge | min-width
    static let badgeSize: CGFloat = 19
    /// css: find-row.css .badge | padding-left
    static let badgePadding: CGFloat = 5
    /// The badge reaches past the corner of the button.
    /// css: find-row.css .badge | top
    static let badgeOffset: CGFloat = -3

    // MARK: Sheets

    /// The grabber at the top of every sheet.
    /// css: specimen.css .sheet .grabber | margin-top
    static let sheetGrabberTop = Space.xs.points
    /// css: specimen.css .sheet .grabber | height
    static let sheetGrabberHeight: CGFloat = 5
    /// The heading row of a sheet: its title and Done.
    /// css: specimen.css .sheet .sheet-head | padding-top
    static let sheetHeadTop = Space.s.points
    /// css: specimen.css .sheet .sheet-head | padding-bottom
    static let sheetHeadBottom = Space.s.points
    /// css: specimen.css .sheet .sheet-head | padding-left
    static let sheetHeadInset = Space.l.points
    /// css: specimen.css .sheet .sheet-head | gap
    static let sheetHeadGap = Space.s.points

    // MARK: Sheet frame

    /// The frame that the edit sheet and the filter sheet share: half the screen height, one detent.
    /// css: sheet.css .hsheet | height | 50%
    static let frameHeightRatio: CGFloat = 0.5
    /// The accessibility text sizes need room for the head and the lines at the same time.
    /// css: sheet.css :root[data-type-size^="AX"] .hsheet:not(.drawn) | height | 85%
    static let frameHeightRatioAccessibility: CGFloat = 0.85
    /// css: sheet.css .hsheet .hs-grab | width
    static let frameGrabberWidth: CGFloat = 36
    /// css: sheet.css .hsheet .hs-grab | height
    static let frameGrabberHeight: CGFloat = 5
    /// css: sheet.css .hsheet .hs-grab | margin-top
    static let frameGrabberTop = Space.s.points
    /// The one header line: back, title and Done. The outer columns share the width, so the title stays centred.
    /// css: sheet.css .hsheet .hs-head | min-height
    static let frameHeadHeight = Measure.hitTarget
    /// css: sheet.css .hsheet .hs-head | padding-top
    static let frameHeadTop = Space.xxs.points
    /// css: sheet.css .hsheet .hs-head | padding-left
    static let frameHeadInset = Space.l.points
    /// css: sheet.css .hsheet .hs-head | padding-right
    static let frameHeadTrailing = Space.l.points
    /// The back chevron sits one level deeper only.
    /// css: sheet.css .hsheet .hs-back | width
    static let frameBackWidth = Measure.hitTarget
    /// css: sheet.css .hsheet .hs-back | margin-left
    static let frameBackMargin = -Space.m.points
    /// css: sheet.css .hsheet .hs-back svg | width
    static let frameBackIconWidth: CGFloat = 11
    /// css: sheet.css .hsheet .hs-back svg | height
    static let frameBackIconHeight: CGFloat = 18
    /// The count line under the title.
    /// css: sheet.css .hsheet .hs-count | padding-bottom
    static let frameCountBottom = Space.xs.points
    /// The one scroll area of the sheet.
    /// css: sheet.css .hsheet .hs-scroll | padding-left
    static let frameScrollInset = Space.l.points
    /// css: sheet.css .hsheet .hs-scroll | padding-right
    static let frameScrollTrailing = Space.l.points
    /// css: sheet.css .hsheet .hs-scroll | padding-bottom
    static let frameScrollBottom = Space.xxl.points
    /// A part that sticks under the header inside the scroll area.
    /// css: sheet.css .hsheet .hs-stick | padding-top
    static let frameStickTop = Space.xs.points
    /// css: sheet.css .hsheet .hs-stick | padding-bottom
    static let frameStickBottom = Space.xxs.points

    // MARK: Filter sheet

    /// The heading of the sheet is the shared frame: title and Done on one line, the result count below.
    /// css: sheet.css .hsheet .hs-head | padding-top
    static let filterHeadTop = Space.xxs.points
    /// css: sheet.css .hsheet .hs-count | padding-bottom
    static let filterHeadBottom = Space.xs.points
    /// css: sheet.css .hsheet .hs-head | padding-left
    static let filterHeadInset = Space.l.points
    /// The kind control of the sheet: Genres, Composers, Conductors and Performers.
    /// The kind control sticks under the header, which gives it its space.
    /// css: filters.css .seg | margin-top
    static let filterKindsTop: CGFloat = 0
    /// css: filters.css .seg | margin-bottom
    static let filterKindsBottom = Space.s.points
    /// css: filters.css .seg | border-top-left-radius
    static let filterKindsCorner: CGFloat = 9
    /// css: filters.css .seg button | min-height
    static let filterKindsHeight: CGFloat = 30
    /// css: filters.js "t-footnote" + (k === fx.kind ? " on" : "" | class
    static let filterKindsLabel = TypeStyle.footnote
    /// When the kinds do not fit at their own width, the strip scrolls and each kind keeps its width.
    /// css: filters.css .hsheet .seg button | padding-left
    static let filterKindsInset = Space.m.points
    /// css: filters.css .seg .seg-rule | height
    static let filterLocalRuleHeight: CGFloat = 18
    /// css: filters.css .seg .seg-rule | margin-left
    static let filterLocalRuleMargin = Space.xs.points
    /// css: filters.css .seg button.toggle-term | gap
    static let filterLocalGap: CGFloat = 4
    /// The fade at the trailing edge of a strip that scrolls on.
    /// css: filters.css .scope-strip::after | width
    static let filterKindsFade = Space.l.points
    /// The gap under the field that narrows the terms.
    /// css: filters.css .narrow | margin-bottom
    static let narrowBottom = Space.s.points
    /// The inset of a term in its row. The hairline spans the list, from the sheet inset.
    /// css: specimen.css .row | padding-left
    static let termInset = Space.l.points
    /// The space on each side of an "and" or "or" word between chips.
    /// css: filters.css .cond .w | margin-left
    static let conditionTermGap = Space.inGroup.points
    /// The albums that an "or" term adds, after its chip.
    /// css: filters.js "w n t-footnote nums" | class
    static let conditionAddedLabel = TypeStyle.footnote
    /// css: classical-filter.css .cond .w.n | margin-right
    static let conditionAddedGap = Space.xs.points
    /// The height of one line of chips: the tap height of a chip.
    /// css: filters.css .cond | line-height
    static let orButtonHeight = Space.xxxl.points + Space.xs.points
    /// The "+ or" button of a condition.
    /// css: filters.css .cond .plus | padding-left
    static let orButtonPadding = Space.m.points
    /// css: filters.css .cond .plus | padding-top
    static let orButtonVertical = Space.xs.points
    /// css: filters.css .cond .plus | border-top-left-radius
    static let orButtonCorner = Radius.full
    /// The chip of a term. It breaks across lines like text: square ends at a break, round at its real ends.
    /// css: filters.css .cond .tchip | padding-top
    static let chipPaddingVertical = Space.xs.points
    /// Every end of the chip pads its text, at a break too.
    /// css: filters.css .cond .tchip .in | padding-left
    static let chipPaddingLeading = Space.m.points
    /// css: filters.css .cond .tchip .in | padding-right
    static let chipPaddingTrailing = Space.s.points
    /// css: filters.css .cond .tchip | border-top-left-radius
    static let chipCorner = Radius.full
    /// The space between the term and its x.
    /// css: filters.css .cond .tchip .x | margin-left
    static let chipRemoveGap = Space.xs.points
    /// The check mark of a term in use.
    /// css: filters.css .term .check | width
    static let termCheckWidth: CGFloat = 16
    /// css: filters.css .term .check | height
    static let termCheckHeight: CGFloat = 14
    /// The field that narrows the terms of one kind.
    /// css: filters.css .narrow | min-height
    static let narrowHeight: CGFloat = 36
    /// css: filters.css .narrow | border-top-left-radius
    static let narrowCorner: CGFloat = 10
    /// css: filters.css .narrow | gap
    static let narrowGap = Space.s.points
    /// css: filters.css .narrow | padding-left
    static let narrowInset = Space.m.points
    /// css: filters.css .narrow svg | width
    static let narrowIcon: CGFloat = 15
    /// css: filters.css .cond | padding-top
    static let conditionsTop = Space.xs.points
    /// css: filters.css .cond | padding-bottom
    static let conditionsBottom = Space.s.points

    // MARK: Classical Filter

    /// The gap above the chip paragraph, and above the scope strip and the find field.
    /// css: classical-filter.css .cf-body | margin-top
    static let classicalFilterPartTop = Space.l.points
    /// css: classical-filter.js "cf-totals t-title3" | class
    static let classicalFilterTotals = TypeStyle.title3
    /// The albums on the server, under the totals.
    /// css: classical-filter.js "cf-server t-footnote secondary" | class
    static let classicalFilterServer = TypeStyle.footnote
    /// The line that names the loss at "has a work".
    /// css: classical-filter.js "{ class: "t-footnote" }" | class
    static let classicalFilterLoss = TypeStyle.footnote
    /// css: classical-filter.css .cf-loss p | padding-bottom
    static let classicalFilterLossBottom = Space.s.points

    /// The sentence under the page title in Onboarding.
    /// css: classical-filter.js "t-subheadline secondary meta" | class
    static let classicalFilterIntro = TypeStyle.subheadline

    // MARK: Tagging guide

    /// The sentence under the title of the guide, and under the title of the albums that lack a tag.
    /// css: guide.html "t-subheadline secondary meta" | class
    static let guideIntro = TypeStyle.subheadline
    /// css: guide.html "guide-name t-body" | class
    static let guideTag = TypeStyle.body
    /// What the tag does, under its name.
    /// css: guide.html "guide-text t-subheadline secondary" | class
    static let guidePurpose = TypeStyle.subheadline
    /// css: guide.html "trail t-subheadline nums" | class
    static let guideCount = TypeStyle.subheadline
    /// The least width of the text beside the count, in em of the body text.
    /// css: guide.css .guide-row .main | flex | 8em
    static let guideTextBasis: CGFloat = 8

    // MARK: Onboarding

    /// The sentence on Klassik, under the title of Welcome.
    /// css: onboarding.html "ob-intro t-body" | class
    static let onboardingIntro = TypeStyle.body
    /// css: onboarding.html .ob-intro | padding-top
    static let onboardingIntroTop = Space.s.points
    /// The gap above the row of the first composers.
    /// css: onboarding.html .ob-first | margin-top
    static let firstComposersTop = Space.xl.points
    /// The gap above the buttons of a step.
    /// css: specimen.css .step-actions | margin-top
    static let stepActionsTop = Space.xl.points
    /// The gap under the buttons of a step that ends its page. The list rounds the last row of a section, and this gap
    /// keeps the button out of the corners.
    /// css: specimen.css .step-actions | margin-top
    static let stepActionsBottom = Space.xl.points
    /// The gap between the buttons of a step, and above the line under them.
    /// css: specimen.css .step-actions | gap
    static let stepActionsGap = Space.m.points
    /// The side inset of the line under the buttons. The list cuts the corners of the row.
    /// css: specimen.css .section-foot | padding-left
    static let stepFootInset = Space.l.points
    /// A label of several lines keeps this space to the edge of its button.
    /// css: specimen.css .step-actions .capsule | padding-block
    static let stepButtonPadding = Space.s.points

    // MARK: Search

    /// The symbol in front of a recent search.
    /// css: search.html .recent .row svg | width
    static let searchRecentIcon: CGFloat = 16
    /// A round button in a row, such as play from here.
    /// css: specimen.css .round | width
    static let roundButton: CGFloat = 32
    /// A round button in a row reaches past the row's text by this much, so the row keeps the height of its text.
    /// css: specimen.css .row .round | margin-top
    static let roundInRow: CGFloat = -6

    // MARK: Buttons and chips

    /// The gap above a row of capsule buttons.
    /// css: specimen.css .button-row | padding-top
    static let buttonRowTop = Space.m.points
    /// css: specimen.css .button-row | gap
    static let buttonRowGap = Space.m.points
    /// css: specimen.css .capsule | min-height
    static let capsuleHeight = Measure.hitTarget
    /// css: specimen.css .capsule | gap
    static let capsuleGap = Space.s.points
    /// css: specimen.css .capsule | padding-left
    static let capsuleInset = Space.l.points
    /// A filter chip is lower than a capsule, so the chips read as a filter, not as buttons of the page.
    /// css: specimen.css .chip | min-height
    static let chipHeight: CGFloat = 30
    /// css: specimen.css .chip | padding-left
    static let chipPadding = Space.m.points
    /// css: person.html .chips | column-gap
    static let chipGap = Space.xs.points
    /// The gap above the chips.
    /// css: person.html .chips | padding-top
    static let chipsTop = Space.m.points
    /// The gap above the Works and About control.
    /// css: specimen.css .segmented | margin-top
    static let segmentedTop = Space.l.points

    /// The inset of the thumb in the Works and About control.
    /// css: specimen.css .segmented | padding-top
    static let segmentedPadding: CGFloat = 2
    /// css: specimen.css .segmented | border-top-left-radius
    static let segmentedCorner = Radius.m
    /// css: specimen.css .segmented button | min-height
    static let segmentedHeight: CGFloat = 32
    /// The soft shadow under the thumb.
    /// css: specimen.css .segmented button.on | box-shadow | 3px
    static let segmentedShadow: CGFloat = 3
    /// css: specimen.css .segmented button.on | box-shadow | 1px
    static let segmentedShadowY: CGFloat = 1
    /// The label of a tab in the Works and About control.
    /// css: specimen.js "segmented t-subheadline" | class
    static let segmentedLabel = TypeStyle.subheadline

    // MARK: Person page

    /// The gap under the name and its line, at the foot of the picture or under the back arrow.
    /// css: picture.css :root[data-page="person"] .hero .person-head | padding-bottom
    static let personHeadBottom = Space.m.points
    /// The gap from the picture to the first block under it. A page without a picture has none.
    /// css: picture.css :root[data-page="person"] .has-pic .hero + * | margin-top
    static let pictureBottom = Space.l.points
    /// The picture height as a share of the screen width.
    /// css: person.html .pic | height | 118vw
    static let pictureRatio: CGFloat = 1.18
    /// css: person.html .pic | height | 470px
    static let pictureMaxHeight: CGFloat = 470
    /// The fade over the picture reaches this far above the name block.
    /// css: person.html .hero | --fade | 96px
    static let pictureFade: CGFloat = 96
    /// The least picture height above the fade.
    /// css: person.html .pic | height | 220px
    static let pictureAboveFade: CGFloat = 220
    /// The blur under the name reaches this far above the name block.
    /// css: picture.css :root[data-page="person"] .hero .pic .blur | height | 72px
    static let pictureBlurAbove: CGFloat = 72
    /// The scrim under the name fades out this far above the name block.
    /// css: picture.css :root[data-page="person"] .hero .pic::after | height | 72px
    static let pictureScrimAbove: CGFloat = 72
    /// Blur and scrim stay full for `space-l` beside the longest text line, then fade out over this width.
    /// css: picture.css :root[data-page="person"] .hero .pic | --side-mask | 64px
    static let pictureSideFade: CGFloat = 64
    /// The column gap of the album grid.
    /// css: person.html .albums | column-gap
    static let albumColumnGap = Space.m.points
    /// The row gap of the album grid.
    /// css: person.html .albums | row-gap
    static let albumRowGap = Space.l.points
    /// css: person.html .albums img | border-top-left-radius
    static let albumCorner = Radius.m
    /// The gap from an album cover to its title. The year follows the title with no gap.
    /// css: person.html "margin-top: var(--space-xs)" | margin-top
    static let albumTitleGap = Space.xs.points

    // MARK: Player page

    /// The gap between the header lines of the player.
    /// css: player.html .hero | row-gap
    static let heroGap = Space.xs.points
    /// The gap under the large cover.
    /// css: player.html .hero .big | margin-bottom
    static let bigCoverBottom = Space.m.points
    /// css: player.html .hero .big | width
    static let bigCover = Measure.coverPage
    /// css: player.html .hero .big | border-top-left-radius
    static let bigCoverCorner = Radius.l
    /// The gap above the facts line, under the names.
    /// css: player.html .hero .facts | margin-top
    static let heroFactsTop = Space.inGroup.points
    /// The gap above Show the player.
    /// css: player.html "flex: none; width: 60%; margin-top: var(--space-m)" | margin-top
    static let showPlayerTop = Space.m.points
    /// The share of the header width that Show the player takes.
    /// css: player.html "flex: none; width: 60%; margin-top: var(--space-m)" | width | 60%
    static let showPlayerShare: CGFloat = 0.6
    /// The largest gap between two controls of the playing row. A narrow row closes the gaps.
    /// css: player.html .mv-controls | column-gap
    static let playerControlGap = Space.xxl.points
    /// css: player.html .mv-controls svg | width
    static let playerControlIcon: CGFloat = 22
    /// css: player.html .mv-controls .main-btn svg | width
    static let playerMainIcon: CGFloat = 30
    /// The gap from the movement number to the movement name.
    /// css: specimen.css .mv-title | column-gap
    static let movementNumberGap = Space.m.points
    /// The gap between the parts of an open movement row.
    /// css: player.html .open-body | row-gap
    static let openGap = Space.s.points
    /// The gap from the playback bar to its times.
    /// css: player.html .bar-box | row-gap
    static let barGap = Space.xs.points
    /// The playback bar of the playing movement. It has no handle.
    /// css: player.html .mv-bar | height
    static let positionBar: CGFloat = 6
    /// How far the touch area of the playback bar reaches above and below it, as a CSS inset: 44 points in all.
    /// css: player.html .mv-bar::after | top
    static let positionBarInset: CGFloat = -19
    /// A listening note at one moment: a dot above the playback bar.
    /// css: player.html .mv-bar .note-dot | width
    static let noteDot: CGFloat = 6
    /// The top of a note dot, from the top of the bar. Each lane of stacked notes sits this far above the one below.
    /// css: player.html .mv-bar .note-dot | top
    static let noteDotTop: CGFloat = -9
    /// The room above the playback bar that `lanes` lanes of note marks take. The first lane sits in the gap above
    /// the bar, as in specimen player.html, so only the lanes above it add room and keep the marks off the names.
    static func noteRoom(lanes: Int) -> CGFloat {
        -noteDotTop * CGFloat(max(lanes - 1, 0))
    }
    /// A listening note over a span: a line above the playback bar.
    /// css: player.html .mv-bar .note-span | height
    static let noteSpan: CGFloat = 4
    /// The top of a note line, from the top of the bar.
    /// css: player.html .mv-bar .note-span | top
    static let noteSpanTop: CGFloat = -8
    /// The outline of a note that is being written, drawn inside the size of a saved mark.
    /// css: player.html .mv-bar .draft | box-shadow | 1px
    static let noteDraftLine: CGFloat = 1
    /// The gap between two notes, as between the credit lines under a work title, and from the last note to the open note or to Add a note here.
    /// css: notes.css .notes | row-gap
    static let noteGap = Space.inGroup.points
    /// Native credit lines include an inherited body-font strut beside their subheadline labels and names.
    /// Notes reserve that height so equal gaps produce equal pitches.
    static var noteLineHeight: CGFloat { UIFont.preferredFont(forTextStyle: .body).lineHeight }
    /// The inset above and below a note row: two rows make one `noteGap`.
    static var noteRowPadding: CGFloat { noteGap / 2 }
    /// The text of a note, its time, its open field and the buttons of the open note.
    /// css: notes.js "note-input t-subheadline" | class
    static let noteText = TypeStyle.subheadline
    /// Save keeps the size of the other buttons and takes the headline weight.
    /// css: notes.css .note-actions .save-note | font-weight
    static let noteSaveWeight = TypeStyle.headline
    /// The tint underline of the open field. It sits below the field and takes no room.
    /// css: notes.css .note-input | box-shadow | 1px
    static let noteUnderline: CGFloat = 1
    /// The height of the player wash. It keeps its colour to `washSolid`, then fades into the page ground.
    /// css: player.html .wash | height
    static let washHeight: CGFloat = 640
    /// The share of the wash height that keeps the full wash colour.
    /// css: player.html .wash | background | 30%
    static let washSolid: CGFloat = 0.3
    /// The rise when an item ends: the old content leaves this far upwards.
    /// css: player.html .rise-out | transform | 40px
    static let riseOut: CGFloat = 40
    /// The rise when an item ends: the next content comes from this far below.
    /// css: player.html "transform: translateY(120px);" | transform | 120px
    static let riseIn: CGFloat = 120
    /// The handle at the top of the player overlay.
    /// css: overlay.css .player-overlay .grab::after | width
    static let grabberWidth: CGFloat = 36
    /// css: overlay.css .player-overlay .grab::after | height
    static let grabberHeight: CGFloat = 5

    // MARK: Mini player and timeline

    /// The play button and the cover of the mini player.
    /// css: pill.css .edge-pill > * | width
    static let pillItem: CGFloat = 48
    /// css: pill.css .edge-pill | column-gap
    static let pillGap = Space.xs.points
    /// css: pill.css .edge-pill | padding-top
    static let pillPadding = Space.xs.points
    /// css: pill.css .edge-pill .cover | border-top-left-radius
    static let pillCoverCorner = Radius.s
    /// The finger clearance between the scrub label and the screen edge.
    /// css: specimen.css .scrub-label | right
    static let scrubLabelEdge = Measure.hitTarget + Space.xs.points + 36
    /// The widest scrub label, as a share of the screen width.
    /// css: specimen.css .scrub-label | max-width | 70vw
    static let scrubLabelWidth: CGFloat = 0.7
    /// css: specimen.css .scrub-label | padding-top
    static let scrubLabelVertical = Space.xs.points
    /// css: specimen.css .scrub-label | padding-left
    static let scrubLabelHorizontal = Space.s.points
    /// css: specimen.css .scrub-label | border-top-left-radius
    static let scrubLabelCorner = Radius.s
    /// css: specimen.css .scrub-label | box-shadow | 10px
    static let scrubLabelShadow: CGFloat = 10
    /// css: specimen.css .scrub-label | box-shadow | 2px
    static let scrubLabelShadowY: CGFloat = 2
    /// css: specimen.css .scrub-label | box-shadow | 0.18
    static let scrubLabelShadowOpacity: CGFloat = 0.18

    // MARK: Chronology

    /// The gap above the name of the composer in focus.
    /// css: chronology.html .chrono-head | padding-top
    static let chronologyHeadTop = Space.xs.points
    /// The heading keeps its height when the name and the line change, so the chart does not jump.
    /// css: chronology.html .chrono-head | min-height
    static let chronologyHeadHeight: CGFloat = 64
    /// The chart stays clear of the timeline on its side.
    /// css: chronology.html .chart | right
    static let chartTimelineGap = Measure.timeline + Space.s.points
    /// css: chronology.html .band-label | left
    static let bandLabelLeading = Space.l.points
    /// The column of decade years at the leading edge of the chart.
    /// css: chronology.html .tick | width
    static let tickWidth: CGFloat = 36
    /// A plain line: a contemporary, or a composer in the overview.
    /// css: chronology.html .line | width
    static let line: CGFloat = 2
    /// The focus composer and the composer last opened.
    /// css: chronology.html .line.focus | width
    static let lineMarked: CGFloat = 4
    /// The composer of what plays.
    /// css: chronology.html .line.playing | width
    static let linePlaying: CGFloat = 4
    /// The line under the finger of a scrub.
    /// css: chronology.html .line.picked | width
    static let linePicked: CGFloat = 6
    /// A line before the work period start, and a composer who was not active in the years of the focus.
    /// css: chronology.html .line.dim | opacity
    static let lineDim: CGFloat = 0.35
    /// A work of a composer who was not active in the years of the focus.
    /// css: chronology.html .dot.dim | opacity
    static let dotDim: CGFloat = 0.35
    /// A work of a contemporary.
    /// css: chronology.html .dot | width
    static let dot: CGFloat = 5
    /// A work of the focus composer.
    /// css: chronology.html .dot.focus | width
    static let dotFocus: CGFloat = 9
    /// The ring of page colour that sets a focus dot off its line.
    /// css: chronology.html .dot.focus | box-shadow | 2px
    static let dotFocusRing: CGFloat = 2
    /// The work that plays.
    /// css: chronology.html .dot.marked | width
    static let dotMarked: CGFloat = 15
    /// css: chronology.html .dot.marked | box-shadow | 4px
    static let dotMarkedRing: CGFloat = 4
    /// css: chronology.html .wrow | gap
    static let workRowGap = Space.s.points
    /// css: chronology.html .wrow | padding-left
    static let workRowPadding = Space.xs.points
    /// css: chronology.html .wrow | border-top-left-radius
    static let workRowCorner = Radius.s
    /// css: chronology.html .pick-label | padding-top
    static let pickLabelVertical = Space.xs.points
    /// The label clears the finger during a scrub.
    /// css: chronology.html .pick-label | --pick-above
    static let pickLabelAbove: CGFloat = 64
    /// css: chronology.html .pick-label | padding-left
    static let pickLabelHorizontal = Space.s.points
    /// css: chronology.html .pick-label | border-top-left-radius
    static let pickLabelCorner = Radius.s
    /// css: chronology.html .pick-label | box-shadow | 10px
    static let pickLabelShadow: CGFloat = 10
    /// css: chronology.html .pick-label | box-shadow | 2px
    static let pickLabelShadowY: CGFloat = 2
    /// css: chronology.html .pick-label | box-shadow | 0.18
    static let pickLabelShadowOpacity: CGFloat = 0.18
    /// The life, the count of works and the work period start.
    /// css: chronology.html "t-subheadline secondary" | class
    static let chronologyLine = TypeStyle.subheadline
    /// The decade years and the period names.
    /// css: chronology.html "tick t-caption2 nums" | class
    static let chronologyYear = TypeStyle.caption2
    /// A row of works, and the scrub label.
    /// css: chronology.html "wrow t-footnote" | class
    static let workRow = TypeStyle.footnote

    // MARK: Local Storage

    /// The height of the bar of the stores.
    /// css: specimen.css .storage-bar | height
    static let storageBar = Space.m.points
    /// The gap between two stores in the bar.
    /// css: specimen.css .storage-bar | gap
    static let storageBarGap = Space.xxs.points
    /// css: specimen.css .storage-bar | border-top-left-radius
    static let storageBarCorner = Radius.xs
    /// The narrowest store in the bar, so that a small store still shows.
    /// css: specimen.css .storage-bar > span | min-width
    static let storageBarMinimum = Space.xxs.points
    /// The colour dot of a store in the list under the bar.
    /// css: specimen.css .storage-dot | width
    static let storageDot = Space.s.points

    // MARK: Status line

    /// The line under the title of Library and Chronology, for a sync and for the lookups.
    /// css: progress-line.js "progress-line t-footnote secondary status-line" | class
    static let statusLine = TypeStyle.footnote
    /// The gap from the mark to the words.
    /// css: specimen.css .status-line | gap
    static let statusGap = Space.s.points
    /// css: specimen.css .status-line | margin-bottom
    static let statusBottom = Space.m.points
    /// The spinner and the pause mark follow the footnote size.
    /// css: specimen.css .status-mark | width | 1.2em
    static let statusMarkEm: CGFloat = 1.2
    /// The quiet ground is as wide as the words.
    /// css: variants/line-ground.css :root[data-lineground] .status-line | padding-top
    static let statusVertical = Space.s.points
    /// css: variants/line-ground.css :root[data-lineground] .status-line | padding-left
    static let statusHorizontal = Space.m.points
    /// css: variants/line-ground.css :root[data-lineground] .status-line | border-top-left-radius
    static let statusCorner = Radius.l
    /// The Chronology sets the line closer to its head, and the chart brings the room below it.
    /// css: chronology.html .chrono-lines .status-line | margin-top
    static let statusChronologyTop = Space.s.points

    // MARK: Back to another tab

    /// The page below starts this dark on a cross-tab Back. No API gives the value of the system pop, so it takes
    /// the system dimming that the specimen copies from the simulator.
    /// css: specimen.css .scrim | background | 0.2
    static let backDimming: CGFloat = 0.2
    /// css: specimen.css [data-theme="dark"] .scrim | background | 0.48
    static let backDimmingDark: CGFloat = 0.48

    // MARK: Library tab

    /// The gap above a row title.
    /// css: library.css .lib-head | padding-top
    static let libraryHeadTop = Space.xxl.points
    /// The gap from a row title to its cards. The title takes the page insets (`sideInsets`), as the cards do.
    /// css: library.css .lib-head | padding-bottom
    static let libraryHeadBottom = Space.s.points
    /// The gap between the cards of a strip.
    /// css: library.css .lib-strip | gap
    static let libraryStripGap = Space.m.points
    /// The gap under a strip or a grid of tiles.
    /// css: library.css .lib-strip | padding-bottom
    static let libraryStripBottom = Space.m.points
    /// The tiles of a row per line.
    /// css: library.css .lib-tiles | grid-template-columns | 3
    static let libraryTileColumns = 3
    /// css: library.css .lib-tiles | row-gap
    static let libraryTileRowGap: CGFloat = 14
    /// css: library.css .lib-tiles | column-gap
    static let libraryTileColumnGap = Space.m.points
    /// The width of every card of a strip up to xxxLarge, whatever its shape. The picture is as wide as the card.
    /// css: library.css .lib-strip .lib-card | width
    static let libraryCard: CGFloat = 100
    /// From AX1 a strip shows this part of the card after its whole cards (`LibraryStrip`).
    /// css: library.css [data-type-size^="AX"] .lib-strip .lib-card | width | 0.6
    static let libraryPeek: CGFloat = 0.6
    /// The initials of a face, as a part of the face width.
    /// css: library.css div.lib-face | font-size | 33cqi
    static let libraryInitials: CGFloat = 0.33
    /// The gap from the picture of a card to its name.
    /// css: library.css .lib-cap | margin-top
    static let libraryCaptionTop = Space.s.points
    /// A card shows the full name in this many lines at most, hyphenated.
    /// css: library.css .lib-name | -webkit-line-clamp
    static let libraryNameLines = 3
    /// The name of a card.
    /// css: library.js "lib-name t-subheadline" | class
    static let libraryName = TypeStyle.subheadline
    /// The one fact line of a card: the same kind for the whole row.
    /// css: library.js "lib-fact t-footnote secondary" | class
    static let libraryFact = TypeStyle.footnote
    /// The gap above the link list.
    /// css: library.css .lib-links | margin-top
    static let libraryLinksTop = Space.xxl.points
    /// The gap between the tiles of the link list.
    /// css: library.css .lib-links | gap
    static let libraryLinksGap: CGFloat = 10
    /// The inset of a link tile.
    /// css: library.css .lib-links a | padding-left
    static let libraryLinkPadding = Space.m.points
    /// css: library.css .lib-links a | border-top-left-radius
    static let libraryLinkCorner = Radius.l
    /// The count in a link tile.
    /// css: library.js "num t-headline" | class
    static let libraryLinkCount = TypeStyle.headline
    /// The gap above the Daily pick.
    /// css: library.css .lib-pick | margin-top
    static let dailyPickTop = Space.s.points
    /// The gap between the sentence and the cover of the Daily pick.
    /// css: library.css .lib-pick .art | margin-left
    static let dailyPickGap = Space.l.points
    /// The cover of the Daily pick: as high as four lines of the sentence, which flows around it.
    /// css: library.css .lib-pick .art | width
    static let dailyPickCover: CGFloat = 133.226
    /// The sentence of the Daily pick. It is the only larger text of the app.
    /// css: library.js "dp-text t-title2" | class
    static let dailyPickText = TypeStyle.title2

    // MARK: Library edit sheet

    /// The line of a row in the edit sheet: title and subtitle.
    /// css: library-edit.css .le-front | min-height
    static let editLineHeight: CGFloat = 58
    /// css: library-edit.css .le-front | padding-left
    static let editLineInset = Space.l.points
    /// css: library-edit.css .le-front | padding-right
    static let editLineTrailing = Space.s.points
    /// css: library-edit.css .le-front | gap
    static let editLineGap = Space.m.points
    /// The title of a line.
    /// css: library-edit.js "le-title t-body" | class
    static let editLineTitle = TypeStyle.body
    /// The subtitle of a line: what the row shows, in words with commas.
    /// css: library-edit.js "le-sub t-footnote secondary" | class
    static let editLineSubtitle = TypeStyle.footnote
    /// The check mark of a choice and of a link.
    /// css: sheet-settings.css .le-check | width
    static let editCheckWidth: CGFloat = 22
    /// The width of the check mark glyph.
    /// css: sheet-settings.css .le-check svg | width
    static let editCheckGlyph: CGFloat = 16
    /// The gap inside a row kind of Add row.
    /// css: library-edit.css .le-kind | gap
    static let editKindGap = Space.m.points
    /// The hairline between lines starts at the title.
    /// css: library-edit.css .le-line + .le-line::before | left
    static let editLineSeparatorInset = Space.l.points
    /// The preview of a row kind in Add row.
    /// css: library-edit.css .le-preview | width
    static let editPreviewWidth: CGFloat = 60
    /// css: library-edit.css .le-preview | height
    static let editPreviewHeight: CGFloat = 36
    /// css: library-edit.css .le-preview | border-top-left-radius
    static let editPreviewCorner: CGFloat = 6
    /// The gap between the lists of the edit sheet.
    /// css: sheet-settings.css .hsheet.settings-sheet .section | margin-top
    static let editSectionTop = Space.s.points
    /// The share of the tint over a selected row of the tab. The tab draws no frame.
    /// css: library-edit.css .le-front.cur | background | 10%
    static let editSelectedTint = 0.1
    /// The share of the tint over a selected line in the edit sheet.
    /// css: specimen.css :is(.sheet, .hsheet) .le-front.cur | background | 10%
    static let editSheetSelectedTint = 0.1
    /// css: specimen.css [data-theme="dark"] :is(.sheet, .hsheet) .le-front.cur | background | 8%
    static let editSheetSelectedTintDark = 0.08
    /// A row kind that the tab already holds (a second Daily pick) is dimmed.
    /// css: library-edit.css .le-kind.off | opacity
    static let editKindOff = 0.45
    /// A cover or face of a row with nothing on this iPhone, while Klassik is offline.
    /// css: specimen.css .off :is(img, .cover, .lib-face, .face) | opacity
    static let dimmedPicture = 0.4

    // MARK: Tips

    /// css: tips.css .tip-body | padding-top
    static let tipPadding = Space.l.points
    /// css: tips.css .tip-body | gap
    static let tipGap = Space.m.points
    /// css: tips.css .tip-text p + p | margin-top
    static let tipLineGap = Space.xs.points

    // MARK: Text

    /// css: specimen.js "offline-line t-footnote secondary" | class
    static let offlineLine = TypeStyle.footnote
    /// css: work.html "offline-why t-footnote secondary" | class
    static let offlineReason = TypeStyle.footnote
    /// css: specimen.css .hero .t-footnote | font-size
    static let heroOfflineReason = TypeStyle.subheadline
    /// css: specimen.css .offline-why | margin-top
    static let offlineReasonTop = Space.s.points
    /// css: specimen.css .offline-line | gap
    static let offlineGap = Space.s.points
    /// css: specimen.css .offline-line | margin-bottom
    static let offlineBottom = Space.m.points
    /// The line in a sheet stands at the text of the lines.
    /// css: sheet-settings.css .hsheet.settings-sheet .offline-line | margin-left
    static let offlineSheetInset = Space.l.points
    /// css: sheet-settings.css .hsheet.settings-sheet .offline-line | margin-top
    static let offlineSheetTop = Space.s.points
    /// The icon follows the footnote size.
    /// css: specimen.css .offline-icon | width | 1.2em
    static let offlineIconEm: CGFloat = 1.2

    /// The page title and the name on a person page.
    /// css: specimen.css h1[class] | font
    static let pageTitle = TypeStyle.pageTitle
    /// A section heading of a content page.
    /// css: specimen.css .section-head | font
    static let sectionHeading = TypeStyle.sectionHeading
    /// The meta line under a page title and the lines of a recording row.
    /// css: work.html "meta t-subheadline" | class
    static let metaLine = TypeStyle.subheadline
    /// A section footnote.
    /// css: work.html "section-foot t-footnote" | class
    static let footnote = TypeStyle.footnote
    /// The label of a capsule button.
    /// css: work.html "capsule filled t-headline" | class
    static let capsuleLabel = TypeStyle.headline
    /// The label of a filter chip.
    /// css: person.html "chip t-subheadline" | class
    static let chipLabel = TypeStyle.subheadline
    /// The favourite mark, in em of the text it follows.
    /// css: specimen.css .fermata | height | 0.64em
    static let fermataHeight: CGFloat = 0.64
    /// css: specimen.css .fermata | width | 1.036em
    static let fermataWidth: CGFloat = 1.036
    /// The gap from a name to the favourite mark after it, in em.
    /// css: specimen.css .fermata | margin-left | 0.25em
    static let fermataGap: CGFloat = 0.25
    /// The tracking of a role label, in em.
    /// css: specimen.css .role .label | letter-spacing | 0.06em
    static let roleLabelTracking: CGFloat = 0.06
}
