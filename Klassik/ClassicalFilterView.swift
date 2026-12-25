import SwiftUI

/// The Classical Filter page of Settings: the totals, the conditions as the chip paragraph of Search, and its picker.
/// Every row scrolls with the page, so nothing sticks under the navigation bar.
struct ClassicalFilterView: View {
    @Environment(AppModel.self) private var model
    /// Opens the tagging guide on the stack of this page.
    let openGuide: () -> Void
    /// Onboarding shows the same page with Continue, and without the return to the default filter.
    var onContinue: (() -> Void)?
    /// The condition that the next term joins with "or".
    @State private var joining: Int?
    @State private var scope = ClassicalFilter.Scope.genres
    @State private var narrowing = ""
    /// Nil until the first count of a synced library is done.
    @State private var choices: [ClassicalFilter.Choice]?

    /// What the list of terms answers. A new library asks it again.
    private struct Question: Equatable {
        let scope: ClassicalFilter.Scope
        let narrowing: String
        let joining: Int?
        let filter: ClassicalFilter
        let syncedAt: Date?
    }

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
            // The rows stand in the section of the page heading. A section of their own would add the system gap under
            // the heading, and the list would cut the corners of a find field that ends a section.
            Group {
                Group {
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
                        ConditionChips(
                            conditions: $library.filter.conditions, joining: $joining, added: library.filterSteps.added
                        )
                        .listRowInsets(
                            EdgeInsets(
                                top: Layout.classicalFilterPartTop + Layout.conditionsTop, leading: 0,
                                bottom: Layout.conditionsBottom, trailing: 0))
                    }
                    if let loss = library.filterSteps.loss {
                        FilterLoss(
                            loss: loss, remove: { library.filter.conditions.remove(.hasWork, joining: &joining) },
                            openGuide: openGuide
                        )
                        .listRowInsets(
                            EdgeInsets(top: 0, leading: 0, bottom: Layout.classicalFilterLossBottom, trailing: 0))
                    }
                    if let onContinue {
                        FilterContinue(library: library, action: onContinue)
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

                // Without a synced library, or without music, the page cannot say what is left. The line at the top names the state.
                if choices?.isEmpty == true, !library.hasNoMusic {
                    Text("No term of this kind is left.")
                        .typeStyle(.subheadline)
                        .foregroundStyle(Palette.textSecondary)
                        .accessibilityIdentifier("filter-none")
                        .termEdges(first: true, last: true)
                }
                ForEach(choices ?? []) { choice in
                    TermRow(name: choice.term.label, count: choice.count, isUsed: used.contains(choice.term)) {
                        // A pick clears the find field, so the next term can be typed at once.
                        narrowing = ""
                        library.filter.conditions.toggle(choice.term, joining: &joining)
                    }
                    .termEdges(first: choice == choices?.first, last: choice == choices?.last)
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
        // The system minimum of a grouped row is taller than a term of the specimen.
        .environment(\.defaultMinListRowHeight, Measure.hitTarget)
        .pageTitle(L("Classical Filter"))
        .environment(\.pageHeadingBottom, onContinue == nil ? Layout.headBottom : Layout.metaTop)
        .task(
            id: Question(
                scope: scope, narrowing: narrowing, joining: joining, filter: library.filter,
                syncedAt: library.syncedAt)
        ) {
            let found = await library.filterChoices(in: scope, narrowing: narrowing, joining: joining)
            // A newer question has its own answer.
            guard !Task.isCancelled else { return }
            choices = found
        }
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
            if library.syncedAt == nil || library.hasNoMusic {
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

/// Says why "has a work" leaves few albums, with a way to remove it and a link to the tagging guide.
private struct FilterLoss: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let loss: ClassicalFilter.Loss
    let remove: () -> Void
    let openGuide: () -> Void

    private enum Target: String {
        case remove, guide
    }

    var body: some View {
        let albums = WorkIndex.Recording.counted(loss.before, .album)
        let text = L(
            "Has a work keeps \(loss.kept.localized()) of \(albums). Klassik finds works through the WORK tag of your files."
        )
        let removal = L("Remove has a work")
        let guide = L("How to Tag")
        let links = [
            SectionCount(label: removal, key: Target.remove.rawValue),
            SectionCount(label: guide, key: Target.guide.rawValue),
        ]
        let style = LinkStyle(contrast: contrast)
        let choice = SectionSentence.link(L("\(removal) or read \(guide)."), counts: links, style: style)
        Text(AttributedString(text + " ") + choice)
            .typeStyle(Layout.classicalFilterLoss)
            .foregroundStyle(Palette.textSecondary)
            .keepsEveryLine()
            .environment(
                \.openURL,
                OpenURLAction { url in
                    switch SectionSentence.key(of: url).flatMap(Target.init(rawValue:)) {
                    case .remove: remove()
                    case .guide: openGuide()
                    case nil: return .discarded
                    }
                    return .handled
                }
            )
            .accessibilityIdentifier("filter-loss")
    }
}
