import SwiftUI

/// The edit and filter sheets share one scroll area under the system bar.
/// A section header stays pinned under the bar.
struct SheetFrame<Content: View>: View {
    let title: LocalizedStringKey
    /// The subtitle of the navigation bar.
    let count: String
    let back: (() -> Void)?
    let done: () -> Void
    /// The start of the accessibility identifiers of the sheet and its Done and Back buttons.
    let identifier: String
    /// False when the content is a `List`, which scrolls by itself and cannot sit in another scroll view.
    let scrolls: Bool
    let content: Content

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
        SheetNavigation(title: Text(title), count: count, back: back, done: done, identifier: identifier) {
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
    }
}

/// The system bar of every sheet. iOS gives it the room for the grabber and centres the title.
struct SheetNavigation<Content: View>: View {
    let title: Text
    var count = ""
    var back: (() -> Void)? = nil
    let done: () -> Void
    var identifier = "sheet"
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .navigationSubtitle(count)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if let back {
                        ToolbarItem(placement: .topBarLeading) {
                            Button(action: back) {
                                Image(systemName: "chevron.backward")
                            }
                            .accessibilityLabel("Back")
                            .accessibilityIdentifier("\(identifier)-back")
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: done)
                            // The plain tint is too light in the dark for the text of a filled button.
                            .buttonStyle(.borderedProminent)
                            .tint(Palette.accentFill)
                            .foregroundStyle(Palette.onAccent)
                            .accessibilityIdentifier("\(identifier)-done")
                    }
                }
                // The stack has its own system ground, which would cover the ground of the sheet.
                .containerBackground(Palette.backgroundElevated, for: .navigation)
                // No row shows behind the title, or above a section header that is pinned under the bar.
                .toolbarBackground(Palette.backgroundElevated, for: .navigationBar)
                .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifier)-sheet")
    }
}

extension View {
    /// The one presentation of every sheet: the elevated colour, and the inset, corners, dimming and shadow that iOS
    /// draws. A custom corner clips only the background inside the system shape, and the page shows through there.
    func systemSheet(_ detents: Set<PresentationDetent>) -> some View {
        transformEnvironment(\.self) { environment in
            environment.paletteOverrides.merge(Palette.sheetGrounds(in: environment)) { $1 }
            environment.isInSheet = true
        }
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.backgroundElevated)
    }

    /// Presents the content in the frame of `SheetFrameHeight`: one height, which the listener cannot drag.
    func sheetFrame() -> some View {
        modifier(SheetFrameHeight())
    }
}

extension EnvironmentValues {
    /// True inside a sheet. A chosen segment then lifts to the ground of the sheet.
    @Entry var isInSheet = false
}

extension Palette {
    /// The grounds inside a sheet, as the shared sheet rule of specimen.css sets them. Rows, fields and chips take
    /// the grouped colour: secondary text on a quiet fill over the elevated colour is below AA in the dark.
    static func sheetGrounds(in environment: EnvironmentValues) -> [Palette: Color.Resolved] {
        let grouped = Palette.backgroundGrouped.resolve(in: environment)
        return [
            .backgroundPage: Palette.backgroundElevated.resolve(in: environment),
            .backgroundRow: grouped,
            .fillQuiet: grouped,
        ]
    }
}

/// The height of the shared frame: half the screen, and more at the accessibility text sizes.
struct SheetFrameHeight: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    static func ratio(at size: DynamicTypeSize) -> CGFloat {
        size.isAccessibilitySize ? Layout.frameHeightRatioAccessibility : Layout.frameHeightRatio
    }

    func body(content: Content) -> some View {
        content.systemSheet([.fraction(Self.ratio(at: typeSize))])
    }
}
