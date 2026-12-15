import SwiftUI

extension View {
    func personMatchMenu(tag: String, composer: Bool) -> some View {
        modifier(PersonMatchMenu(tag: tag, composer: composer))
    }
}

private struct PersonMatchMenu: ViewModifier {
    let tag: String
    let composer: Bool
    @State private var choosing = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Choose Another Person", systemImage: "person.crop.circle") { choosing = true }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                    .accessibilityIdentifier("page-menu")
                }
            }
            .sheet(isPresented: $choosing) {
                PersonMatchSheet(tag: tag, composer: composer)
            }
    }
}

private struct PersonMatchSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let tag: String
    let composer: Bool
    @State private var matches: [PersonMatch] = []

    private var selected: String? {
        composer ? model.people.qid(ofComposer: tag) : model.people.qid(ofPerformer: tag)
    }

    var body: some View {
        SheetFrame(
            title: "Choose Person", count: L("\(matches.count) results"),
            done: { dismiss() }, identifier: "person-match"
        ) {
            EditCard {
                ForEach(matches) { match in
                    choice(match, title: match.name, description: match.description)
                    LineSeparator()
                }
                choice(nil, title: L("None of These"), description: L("The page shows the tags only."))
            }
            Text(
                L(
                    "Wikidata results for “\(tag)”. Your choice stays for this tag. The background pass never changes it."
                )
            )
            .typeStyle(.footnote)
            .foregroundStyle(Palette.textSecondary)
            .padding(.horizontal, Layout.editLineInset)
            .padding(.top, Layout.editSectionTop)
        }
        .sheetFrame()
        .task {
            let facts = composer ? model.people.facts(ofComposer: tag) : model.people.facts(ofPerformer: tag)
            let current = facts.map { PersonMatch(qid: $0.qid, name: $0.name, description: $0.description) }
            matches = current.map { [$0] } ?? []
            let found = await model.people.personMatches(named: tag)
            guard !Task.isCancelled else { return }
            if let current {
                matches =
                    [found.first { $0.qid == current.qid } ?? current]
                    + found.filter { $0.qid != current.qid }
            } else {
                matches = found
            }
        }
    }

    private func choice(_ match: PersonMatch?, title: String, description: String?) -> some View {
        let isSelected = selected == match?.qid
        return Button {
            model.people.choosePerson(match, tag: tag, composer: composer)
        } label: {
            HStack(spacing: Layout.editLineGap) {
                Image(systemName: "checkmark")
                    .foregroundStyle(Palette.tint)
                    .frame(width: Layout.editCheckWidth)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                    Text(verbatim: title).foregroundStyle(Palette.textPrimary)
                    if let description {
                        Text(verbatim: description)
                            .typeStyle(.subheadline)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .typeStyle(.body)
            .padding(.horizontal, Layout.editLineInset)
            .padding(.vertical, Layout.rowPadding)
            .frame(minHeight: Layout.editLineHeight)
            .contentShape(.rect)
        }
        .buttonStyle(FlatPress())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(match.map { "person-match-\($0.qid)" } ?? "person-match-none")
    }
}

/// The plain list of a person page. The composer and the performer page share it, so they differ only where their
/// content differs. A grouped list adds its own top margin and section gaps, which person.html does
/// not have.
struct PersonPageList<Content: View>: View {
    @ViewBuilder let content: (GeometryProxy) -> Content

    var body: some View {
        GeometryReader { proxy in
            List {
                Group { content(proxy) }
                    .listRowBackground(Color.clear)
                    .listSectionSeparator(.hidden)
                    .pageRow()
            }
            .listStyle(.plain)
            .listSectionSeparator(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .environment(\.defaultMinListHeaderHeight, 0)
            .environment(\.isPageList, true)
            .scrollContentBackground(.hidden)
            .pageContentPosition()
            .background(Palette.backgroundPage)
            .ignoresSafeArea(.container, edges: .top)
        }
    }
}

/// The About tab of a person page: the Wikidata biography and credits, then the tags. `tags` gives the rows under
/// "Your tags"; the first row hides its top hairline and the last its bottom one. `kind` names the person in the
/// text and prefixes the accessibility identifiers.
struct PersonAbout<Tags: View>: View {
    let facts: PersonFacts?
    let kind: String
    @ViewBuilder let tags: Tags

    var body: some View {
        if let facts {
            if let bio = facts.bio {
                Section {
                    SectionHeading("Biography")
                    Text(bio)
                        .ink()
                        .accessibilityIdentifier("\(kind)-bio")
                        .listRowSeparator(.hidden)
                }
            }
            if !facts.credits.isEmpty {
                Section {
                    SectionHeading("Credits")
                    ForEach(facts.credits, id: \.self) { credit in
                        CreditRow(credit: credit)
                            .itemSeparator(first: credit == facts.credits.first, last: credit == facts.credits.last)
                    }
                }
            }
        } else {
            Section {
                Text(
                    kind == "composer"
                        ? L("Wikidata has no facts for this composer. Klassik shows your tags.")
                        : L("Wikidata has no facts for this performer. Klassik shows your tags.")
                )
                .foregroundStyle(Palette.textSecondary)
                .listRowSeparator(.hidden)
            }
        }
        Section {
            SectionHeading("Your tags")
            tags
        }
    }
}
