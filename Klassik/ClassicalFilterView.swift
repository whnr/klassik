import SwiftUI

/// The Classical Filter page of Settings: the totals, the conditions as the chip paragraph of Search, and its picker.
/// Every row scrolls with the page, so nothing sticks under the navigation bar.
struct ClassicalFilterView: View {
    @Environment(AppModel.self) private var model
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
            // One section holds the head, the terms and the foot. The list rounds the first and the last row of a
            // section, and so it would cut the corners of a find field that ends one.
            Section {
                Group {
                    FilterTotals(library: library)
                        .listRowInsets(.vertical, 0)
                    if !library.filter.conditions.isEmpty {
                        ConditionChips(conditions: $library.filter.conditions, joining: $joining)
                            .listRowInsets(
                                EdgeInsets(
                                    top: Layout.classicalFilterPartTop + Layout.conditionsTop, leading: 0,
                                    bottom: Layout.conditionsBottom, trailing: 0))
                    }
                    TermPickerHead(
                        scopes: ClassicalFilter.Scope.allCases, title: \.title, prompt: scope.findPrompt, scope: $scope,
                        narrowing: $narrowing, style: Self.scopeStyle
                    )
                    .listRowInsets(
                        EdgeInsets(
                            top: Layout.classicalFilterPartTop, leading: 0, bottom: Layout.narrowBottom, trailing: 0))
                }
                .listRowSeparator(.hidden)

                let terms = library.filterTerms(in: scope, narrowing: narrowing)
                if terms.isEmpty {
                    Text("No term of this kind is left.")
                        .typeStyle(.subheadline)
                        .foregroundStyle(Palette.textSecondary)
                        .accessibilityIdentifier("filter-none")
                        .termEdges(first: true, last: true)
                }
                ForEach(terms, id: \.self) { term in
                    TermRow(name: term.label, isUsed: used.contains(term)) {
                        // A pick clears the find field, so the next term can be typed at once.
                        narrowing = ""
                        library.filter.conditions.toggle(term, joining: &joining)
                    }
                    .termEdges(first: term == terms.first, last: term == terms.last)
                }

                Text(
                    "Terms in one condition join with or; conditions join with and. An album counts when more than half of its tracks match; then all of its tracks count. Klassik keeps the filter on this iPhone, for this server and user."
                )
                .typeStyle(.footnote)
                .foregroundStyle(Palette.textSecondary)
                .keepsEveryLine()
                .listRowInsets(.top, Layout.footTop)
                .listRowInsets(.bottom, 0)
                .listRowSeparator(.hidden)
            }
            .listRowBackground(Color.clear)

            Section {
                Button("Restore Default Filter") {
                    joining = nil
                    library.restoreDefaultFilter()
                }
                .disabled(library.filter == library.defaultFilter)
                .accessibilityIdentifier("restore-default-filter")
            }
        }
        // The system minimum of a grouped row is taller than a term of the specimen.
        .environment(\.defaultMinListRowHeight, Measure.hitTarget)
        .pageTitle(L("Classical Filter"))
    }
}

extension View {
    /// The edges of a term on the page ground. The hairline starts at the name and ends at the edge of the list.
    fileprivate func termEdges(first: Bool, last: Bool) -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: Layout.termInset, bottom: 0, trailing: Layout.termInset))
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width + Layout.termInset }
            .itemSeparator(first: first, last: last)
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
                Text(library.statusText ?? "")
                    .typeStyle(Layout.classicalFilterServer)
                    .foregroundStyle(Palette.textSecondary)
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
