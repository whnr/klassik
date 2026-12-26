import SwiftUI

/// The conditions of a search in the shared half-height sheet frame: the conditions as one paragraph of chips, the
/// kind picker and the find field pinned under the header, and the terms. Each term shows what a tap does.
struct FilterSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var conditions: [Search.Condition]
    /// The condition that the next term joins with "or".
    @Binding var joining: Int?
    /// The result rows of the page. Each term counts the rows that a tap on it leaves.
    let pool: Search.Pool
    /// The rows of the page, or nil while the page has no search to count.
    let results: Int?
    /// Done keeps the search as a recent search.
    let done: () -> Void
    var title: LocalizedStringKey = "Filters"
    var back: (() -> Void)? = nil
    var editsLibrary = false
    /// What the count names; a list page counts its own items.
    var noun = WorkIndex.Recording.Noun.result
    /// Search mixes kinds of items, so it keeps On this iPhone only.
    var switches: [Search.Term] = [.onThisIPhone]
    @State private var scope: Search.Scope = .composers
    @State private var narrowing = ""

    var body: some View {
        let choices = model.library.searchFilters.choices(
            in: scope, conditions: conditions, joining: joining, narrowing: narrowing, pool: pool)
        SheetFrame(
            title: title, count: count, back: back, done: finish, identifier: "filter"
        ) {
            if !conditions.isEmpty {
                ConditionChips(conditions: $conditions, joining: $joining)
            }
            Section {
                if choices.isEmpty && model.library.hasSearchFilters {
                    // The Roles scope stays when the library tags no subRole, and says so; another kind can be empty
                    // because conditions hide its terms, so it claims nothing about the library.
                    Text(
                        scope == .roles && model.library.index.roleTags.spelling.isEmpty
                            ? "No recording tags the role of a performer." : "No term of this kind is left."
                    )
                    .typeStyle(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(minHeight: Measure.hitTarget)
                    .accessibilityIdentifier("filter-none")
                }
                ForEach(choices) { choice in
                    TermRow(name: choice.term.name, count: choice.count, isUsed: choice.effect == .check) {
                        pick(choice)
                    }
                    Divider()
                }
            } header: {
                TermPickerHead(
                    scopes: Search.Scope.allCases, title: \.title, prompt: scope.findPrompt, scope: $scope,
                    narrowing: $narrowing, trailing: AnyView(switchButtons)
                )
                .padding(.top, Layout.frameStickTop)
                .padding(.bottom, Layout.frameStickBottom)
                .frame(maxWidth: .infinity)
                .background(Palette.backgroundElevated)
            }
        }
        .sheetFrame()
        .presentationBackgroundInteraction(editsLibrary ? .enabled : .disabled)
    }

    /// The switches close the strip after a hairline, because they are not scopes.
    private var switchButtons: some View {
        HStack(spacing: 0) {
            Divider()
                .frame(height: Layout.filterLocalRuleHeight)
                .padding(.horizontal, Layout.filterLocalRuleMargin)
                .accessibilityHidden(true)
            ForEach(switches, id: \.self) { switchButton($0) }
        }
    }

    private func switchButton(_ term: Search.Term) -> some View {
        let selected = conditions.contains { $0.terms.contains(term) }
        return Button {
            conditions.toggle(term, joining: &joining)
        } label: {
            HStack(spacing: Layout.filterLocalGap) {
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                Text(verbatim: term.label)
            }
            .typeStyle(Layout.filterKindsLabel)
            .fontWeight(selected ? .semibold : nil)
            .foregroundStyle(Palette.tint)
            .padding(.horizontal, Layout.filterKindsInset)
            .frame(minHeight: Layout.filterKindsHeight)
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(
            term == .favourites ? "filter-favourites" : term == .neverHeard ? "filter-unheard" : "filter-iphone")
    }

    private var count: String {
        guard let results, model.library.hasSearchFilters else { return "" }
        return WorkIndex.Recording.count(results, noun)
    }

    private func finish() {
        done()
        dismiss()
    }

    /// A pick clears the narrowing field, so the next term can be typed at once.
    private func pick(_ choice: Search.Choice) {
        narrowing = ""
        conditions.toggle(choice.term, joining: &joining)
    }
}
