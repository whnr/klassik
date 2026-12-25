import SwiftUI

/// The frame that the Library edit sheet and the Search filter sheet share (the specimen sheet frame): one header
/// line, a footnote line for a count, and one scroll area. A back chevron shows only one level deeper, and Done
/// closes. Changes apply at once, so the frame has no Cancel.
/// A part that must stay under the header goes in a `Section` with a header: the scroll area pins it.
struct SheetFrame<Content: View>: View {
    let title: LocalizedStringKey
    /// The line under the title. Empty keeps the line, so the scroll area does not move when a count appears.
    let count: String
    let back: (() -> Void)?
    let done: () -> Void
    /// The start of the accessibility identifiers of the sheet and its Done, Back and count.
    let identifier: String
    /// False when the content is a `List`, which scrolls by itself and cannot sit in another scroll view.
    let scrolls: Bool
    let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var hitTarget = Layout.frameHeadHeight

    init(
        title: LocalizedStringKey, count: String = "", back: (() -> Void)? = nil, done: @escaping () -> Void,
        identifier: String = "sheet", scrolls: Bool = true, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.count = count
        self.back = back
        self.done = done
        self.identifier = identifier
        self.scrolls = scrolls
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Text(verbatim: count.isEmpty ? "\u{200B}" : count)
                .typeStyle(.footnote)
                .monospacedDigit()
                .foregroundStyle(Palette.textSecondary)
                .padding(.horizontal, Layout.frameHeadInset)
                .padding(.bottom, Layout.frameCountBottom)
                .accessibilityIdentifier("\(identifier)-count")
                .accessibilityHidden(count.isEmpty)
            if scrolls {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        content
                    }
                    .padding(.leading, Layout.frameScrollInset)
                    .padding(.trailing, Layout.frameScrollTrailing)
                    .padding(.bottom, Layout.frameScrollBottom)
                }
                .scrollDismissesKeyboard(.interactively)
            } else {
                content
                    .contentMargins(.leading, Layout.frameScrollInset, for: .scrollContent)
                    .contentMargins(.trailing, Layout.frameScrollTrailing, for: .scrollContent)
                    .contentMargins(.bottom, Layout.frameScrollBottom, for: .scrollContent)
                    .frame(maxHeight: .infinity)
            }
        }
        .background(Palette.backgroundGrouped)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifier)-sheet")
    }

    /// Back, title and Done on one line. The outer columns share what the title leaves, so the title stays centred and
    /// takes the width that it needs. From the accessibility sizes the title has the first line to itself, and Back and
    /// Done share the second.
    @ViewBuilder private var header: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 0) {
                titleText
                HStack(spacing: 0) {
                    backColumn
                    doneButton
                }
            }
            .padding(.top, Layout.frameHeadTop)
            .padding(.horizontal, Layout.frameHeadInset)
        } else {
            HStack(spacing: 0) {
                backColumn.frame(minWidth: hitTarget, maxWidth: .infinity, alignment: .leading)
                // The title is measured first, so the columns beside it share only what is left.
                titleText.layoutPriority(1)
                doneButton.frame(minWidth: hitTarget, maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.top, Layout.frameHeadTop)
            .padding(.horizontal, Layout.frameHeadInset)
            .frame(minHeight: hitTarget)
        }
    }

    private var titleText: some View {
        Text(title)
            .typeStyle(.headline)
            .foregroundStyle(Palette.textPrimary)
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("\(identifier)-heading")
    }

    /// The spacer keeps the column at its width when there is no Back.
    private var backColumn: some View {
        HStack(spacing: 0) {
            if let back {
                Button(action: back) {
                    Image(systemName: "chevron.left")
                        .fontWeight(.semibold)
                        .frame(width: hitTarget, height: hitTarget)
                        .contentShape(Rectangle())
                }
                .padding(.leading, Layout.frameBackMargin)
                .accessibilityLabel("Back")
                .accessibilityIdentifier("\(identifier)-back")
            }
            Spacer(minLength: 0)
        }
    }

    private var doneButton: some View {
        Button("Done", action: done)
            .typeStyle(.headline)
            .frame(minHeight: hitTarget)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityIdentifier("\(identifier)-done")
    }
}

extension View {
    /// The one presentation of every sheet: the system grabber and corner over an opaque background. A half sheet
    /// floats in its own system shape. A custom corner clips only the background inside it, and the page shows
    /// through at the corners.
    func systemSheet(_ detents: Set<PresentationDetent>, background: Palette) -> some View {
        presentationDetents(detents)
            .presentationDragIndicator(.visible)
            .presentationBackground(background)
    }

    /// Presents the content in the frame of `SheetFrameHeight`: one height, which the listener cannot drag.
    func sheetFrame() -> some View {
        modifier(SheetFrameHeight())
    }
}

/// The height of the shared frame: half the screen, and more at the accessibility text sizes.
struct SheetFrameHeight: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    static func ratio(at size: DynamicTypeSize) -> CGFloat {
        size.isAccessibilitySize ? Layout.frameHeightRatioAccessibility : Layout.frameHeightRatio
    }

    func body(content: Content) -> some View {
        content.systemSheet([.fraction(Self.ratio(at: typeSize))], background: Palette.backgroundGrouped)
    }
}
