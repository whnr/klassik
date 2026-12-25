import SwiftUI

/// The Classical Filter page of Settings: the totals, the conditions as the chip paragraph of Search, and its picker.
/// Every row scrolls with the page, so nothing sticks under the navigation bar.
struct ClassicalFilterView: View {
    @Environment(AppModel.self) private var model
    /// Onboarding shows the same page with Continue, and without the return to the default filter.
    var onContinue: (() -> Void)?
    /// The condition that the next term joins with "or".
    @State private var joining: Int?
    @State private var scope = ClassicalFilter.Scope.genres
    @State private var narrowing = ""

    /// Two scopes share the width, so the strip does not scroll.
    private static let scopeStyle: PageTabsStyle = {
        var style = PageTabsStyle.kinds
        style.scrolls = false
        return style
    }()

    var body: some View {
        @Bindable var library = model.library
        let used = Set(library.filter.conditions.flatMap(\.terms))
        PageForm {
            Section {
                if onContinue != nil {
                    Text("Choose the music that Klassik shows. You can change it later in Settings.")
                        .typeStyle(Layout.classicalFilterIntro)
                        .foregroundStyle(Palette.textSecondary)
                        .keepsEveryLine()
                        .listRowInsets(.top, 0)
                        .listRowInsets(.bottom, Layout.headBottom)
                }
                FilterTotals(library: library)
                    .listRowInsets(.vertical, 0)
                if !library.filter.conditions.isEmpty {
                    ConditionChips(conditions: $library.filter.conditions, joining: $joining)
                        .listRowInsets(
                            EdgeInsets(
                                top: Layout.classicalFilterPartTop, leading: 0, bottom: Layout.conditionsBottom,
                                trailing: 0))
                }
                if let onContinue {
                    FilterContinue(library: library, action: onContinue)
                }
                TermPickerHead(
                    scopes: ClassicalFilter.Scope.allCases, title: \.title, prompt: scope.findPrompt, scope: $scope,
                    narrowing: $narrowing, style: Self.scopeStyle
                )
                .listRowInsets(
                    EdgeInsets(top: Layout.classicalFilterPartTop, leading: 0, bottom: 0, trailing: 0))
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listSectionSpacing(Layout.narrowBottom)

            Section {
                let terms = library.filterTerms(in: scope, narrowing: narrowing)
                if terms.isEmpty {
                    Text("No term of this kind is left.")
                        .typeStyle(.subheadline)
                        .foregroundStyle(Palette.textSecondary)
                        .accessibilityIdentifier("filter-none")
                }
                ForEach(terms, id: \.self) { term in
                    TermRow(name: term.label, isUsed: used.contains(term)) {
                        // A pick clears the find field, so the next term can be typed at once.
                        narrowing = ""
                        library.filter.conditions.toggle(term, joining: &joining)
                    }
                    .listRowInsets(.vertical, 0)
                }
            } footer: {
                Text(
                    "Terms in one condition join with or; conditions join with and. An album counts when more than half of its tracks match; then all of its tracks count. Klassik keeps the filter on this iPhone, for this server and user."
                )
            }

            if onContinue == nil {
                Section {
                    Button("Restore Default Filter") {
                        joining = nil
                        library.restoreDefaultFilter()
                    }
                    .disabled(library.filter == library.defaultFilter)
                    .accessibilityIdentifier("restore-default-filter")
                }
            }
        }
        .pageTitle(L("Classical Filter"))
        .environment(\.pageHeadingBottom, onContinue == nil ? Layout.headBottom : Layout.metaTop)
    }
}

/// What the filter lets through. It comes first, so each change shows its effect at the top.
private struct FilterTotals: View {
    let library: Library
    @Environment(\.dynamicTypeSize) private var typeSize

    private var text: String {
        let totals = library.totals
        let counts: [(Int, WorkIndex.Recording.Noun)] = [
            (totals.composers, .composer), (totals.works, .work), (totals.albums, .album),
        ]
        // A total stays on one line. At the accessibility sizes a line can be too short for the number and its word.
        return counts.map {
            typeSize.isAccessibilitySize
                ? WorkIndex.Recording.counted($0, $1) : WorkIndex.Recording.count($0, $1)
        }
        .joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if library.syncedAt == nil {
                LibraryReadStatus()
            } else {
                Text(text)
                    .typeStyle(Layout.classicalFilterTotals)
                    .foregroundStyle(Palette.textPrimary)
                    .keepsEveryLine()
                    .accessibilityIdentifier("filter-totals")
                Text("of \(library.albumCount) albums on the server")
                    .typeStyle(Layout.classicalFilterServer)
                    .foregroundStyle(Palette.textSecondary)
                    .keepsEveryLine()
                    .accessibilityIdentifier("filter-server-albums")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: text) { AccessibilityNotification.Announcement(text).post() }
    }
}
