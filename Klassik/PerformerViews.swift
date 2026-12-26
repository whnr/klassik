import SwiftUI

/// The look of the control: the person page tabs, or the kinds of the filter sheet.
struct PageTabsStyle {
    var label: TypeStyle
    var height: CGFloat
    var corner: CGFloat
    /// The filter sheet sets the chosen kind in bold.
    var boldSelection: Bool
    /// Each kind takes its own width in a strip that scrolls, as filters.css .hsheet .seg does. A partial label at the
    /// edge signals more kinds.
    var scrolls = false

    static let page = PageTabsStyle(
        label: Layout.segmentedLabel, height: Layout.segmentedHeight, corner: Layout.segmentedCorner,
        boldSelection: false)
    static let kinds = PageTabsStyle(
        label: Layout.filterKindsLabel, height: Layout.filterKindsHeight, corner: Layout.filterKindsCorner,
        boldSelection: true, scrolls: true)
}

/// The tabs of a person page, drawn flat as specimen.css .segmented draws them. The thumb slides to the chosen tab
/// and the content under it changes at once. The system segmented control draws glass that morphs between the
/// states, which this page does not want.
struct PageTabs<Tab: Hashable>: View {
    let tabs: [Tab]
    let title: (Tab) -> String
    @Binding var selection: Tab
    var style = PageTabsStyle.page
    var trailing: AnyView? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isInSheet) private var isInSheet
    /// Dynamic Type scales both heights by the factor of the page height.
    @ScaledMetric(relativeTo: .subheadline) private var scaledHeight = Layout.segmentedHeight
    private var scale: CGFloat { scaledHeight / Layout.segmentedHeight }

    @State private var atEnd = false

    var body: some View {
        if style.scrolls {
            scrollingTabs
        } else {
            equalTabs
        }
    }

    private func label(_ tab: Tab) -> some View {
        Text(title(tab))
            .typeStyle(style.label)
            .fontWeight(style.boldSelection && tab == selection ? .semibold : nil)
            .foregroundStyle(Palette.textPrimary)
    }

    private var scrollingTabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(tabs, id: \.self) { tab in
                        Button {
                            selection = tab
                        } label: {
                            label(tab)
                                .fixedSize()
                                .padding(.horizontal, Layout.filterKindsInset)
                                .frame(minHeight: style.height * scale)
                                .background {
                                    if tab == selection {
                                        RoundedRectangle(cornerRadius: style.corner - Layout.segmentedPadding)
                                            .fill(isInSheet ? Palette.backgroundElevated : Palette.backgroundRow)
                                            .shadow(
                                                color: .black.opacity(0.12), radius: Layout.segmentedShadow,
                                                y: Layout.segmentedShadowY)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(FlatPress())
                        .accessibilityAddTraits(tab == selection ? .isSelected : [])
                        .id(tab)
                    }
                    if let trailing { trailing }
                }
                .padding(Layout.segmentedPadding)
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.x + geometry.containerSize.width >= geometry.contentSize.width - 1
            } action: { _, end in
                atEnd = end
            }
            .onAppear { proxy.scrollTo(selection, anchor: .leading) }
            .onChange(of: selection) {
                Motion.scroll(reduceMotion: reduceMotion) { proxy.scrollTo(selection, anchor: .leading) }
            }
        }
        .background(Palette.fillQuiet, in: RoundedRectangle(cornerRadius: style.corner))
        .clipShape(RoundedRectangle(cornerRadius: style.corner))
        .overlay(alignment: .trailing) {
            if !atEnd {
                LinearGradient(
                    // filters.css .scope-strip::after fades to --color-background-elevated.
                    colors: [Palette.backgroundElevated.color.opacity(0), Palette.backgroundElevated.color],
                    startPoint: .leading, endPoint: .trailing
                )
                .frame(width: Layout.filterKindsFade)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var equalTabs: some View {
        let chosen = tabs.firstIndex(of: selection) ?? 0
        return HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { tab in
                Button {
                    selection = tab
                } label: {
                    label(tab)
                        .frame(maxWidth: .infinity, minHeight: style.height * scale)
                        .contentShape(Rectangle())
                }
                .buttonStyle(FlatPress())
                .accessibilityAddTraits(tab == selection ? .isSelected : [])
            }
        }
        .background(alignment: .leading) {
            GeometryReader { proxy in
                let width = proxy.size.width / CGFloat(max(tabs.count, 1))
                RoundedRectangle(cornerRadius: style.corner - Layout.segmentedPadding)
                    .fill(Palette.backgroundRow)
                    .shadow(color: .black.opacity(0.12), radius: Layout.segmentedShadow, y: Layout.segmentedShadowY)
                    .frame(width: width, height: proxy.size.height)
                    .offset(x: width * CGFloat(chosen))
                    .animation(Motion.glide.animation(reduceMotion: reduceMotion), value: chosen)
            }
            .accessibilityHidden(true)
        }
        .padding(Layout.segmentedPadding)
        .background(Palette.fillQuiet, in: RoundedRectangle(cornerRadius: style.corner))
        .accessibilityElement(children: .contain)
    }
}

/// A press dims the label and nothing else: no glass, no scale, no row highlight.
struct FlatPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
