import SwiftUI

/// A composer as a person: a picture, the name, a description line, a Chronology button, and the tabs Works and
/// About. Facts come from Wikidata; the tags stay the truth for the works.
struct ComposerPage: View {
    enum Tab: Hashable {
        case works, about
    }

    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let composer: WorkIndex.Composer
    @State private var tab = Tab.works
    @State private var chips: Set<String> = []
    /// The open sets. Their works are rows of the list, so opening one adds rows below its title and the list
    /// keeps its offset. A system disclosure group scrolls the list to its new rows.
    @State private var openSets: Set<ComposerWorks.SetID> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Setting.separatesPartialWorks.rawValue) private var separatesPartial = true

    var body: some View {
        let people = model.people
        let artistIDs = composer.works.compactMap { model.enrichment.facts(of: $0)?.composerID }
        let facts = people.facts(of: .composer(composer.name))
        let catalogue = ComposerWorks(composer, facts: { model.enrichment.facts(of: $0) })
        PersonPageList { proxy in
            content(proxy: proxy, facts: facts, catalogue: catalogue)
        }
        .navigationTitle(composer.name)
        .navigationBarTitleDisplayMode(.inline)
        .personMatchMenu(.composer(composer.name))
        // A person page puts all its covers in front of the cover queue (ADR 0059).
        .onAppear { model.albumCovers.prefer(composer.works.flatMap { $0.recordings.compactMap(\.songs.first) }) }
        .task(id: artistIDs + [Localization.shared.textLanguages.key]) {
            await people.resolve(.composer(composer.name), artistIDs: artistIDs)
        }
    }

    @ViewBuilder private func content(
        proxy: GeometryProxy, facts: PersonFacts?, catalogue: ComposerWorks
    ) -> some View {
        PersonHero(
            name: composer.name, facts: facts, line: facts?.descriptionLine, kind: .composer,
            topInset: proxy.safeAreaInsets.top, width: proxy.size.width, spacesChronology: true
        )
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        Button {
            model.chronology.show(composer: composer.name, playing: model.playingWork)
            navigator.showChronology()
        } label: {
            Text(navigator.selection == .chronology ? "Back to Chronology" : "Chronology")
                .typeStyle(Layout.capsuleLabel)
                .foregroundStyle(Palette.tint)
                .frame(maxWidth: .infinity, minHeight: Layout.capsuleHeight)
                .background(Palette.fillQuiet, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(FlatPress())
        // The gap above the button belongs to the hero, which knows whether a picture shows.
        .pageEdges()
        .listRowSeparator(.hidden)
        .accessibilityIdentifier("composer-chronology")
        PageTabs(tabs: [Tab.works, .about], title: { $0 == .works ? L("Works") : L("About") }, selection: $tab)
            .pageEdges(top: Layout.segmentedTop)
            .listRowSeparator(.hidden)
            .accessibilityIdentifier("composer-tabs")
        ResolutionNotice(tag: composer.name)
            .listRowSeparator(.hidden)
        switch tab {
        case .works: worksTab(catalogue)
        case .about: aboutTab(facts)
        }
    }

    @ViewBuilder private func worksTab(_ catalogue: ComposerWorks) -> some View {
        let genres = catalogue.genres
        let parts = catalogue.parts(
            filter: chips, favourites: Set(model.recordingOrder.favouriteWorks.map(\.id)),
            separatingPartial: separatesPartial)
        if !genres.isEmpty {
            GenreChips(genres: genres, selection: $chips)
                .listRowInsets(EdgeInsets(top: Layout.chipsTop, leading: 0, bottom: 0, trailing: 0))
                .listRowSeparator(.hidden)
        }
        ForEach(parts) { part in
            worksSection(part)
        }
        let rows = parts.flatMap(\.rows)
        if rows.isEmpty {
            Text("No works with these genres.")
                .foregroundStyle(Palette.textSecondary)
                .listRowSeparator(.hidden)
        }
        if composer.works.contains(where: { !$0.isTagged }) {
            Section {
            } footer: {
                Text("Albums without a WORK tag show as one work each.")
            }
        }
    }

    @ViewBuilder private func worksSection(_ part: ComposerWorks.Part) -> some View {
        let rows = part.rows
        Section {
            CountedHeading(part.title, count: rows.reduce(0) { $0 + $1.works.count })
            ForEach(rows) { row in
                Group {
                    switch row {
                    case .work(let work):
                        WorkRow(work: work)
                    case .set(let name, let works):
                        setRow(id: part.setID(named: name), works: works, row: row, rows: rows)
                    }
                }
                .itemSeparator(first: row.id == rows.first?.id, last: row.id == rows.last?.id)
            }
        }
    }

    /// The title of a set stays where it is. Its works unfold as rows below it, without scrolling.
    @ViewBuilder private func setRow(
        id: ComposerWorks.SetID, works: [WorkIndex.Work], row: ComposerWorks.Row, rows: [ComposerWorks.Row]
    ) -> some View {
        let isOpen = openSets.contains(id)
        Button {
            withAnimation(Motion.open.animation(reduceMotion: reduceMotion)) {
                if isOpen { openSets.remove(id) } else { openSets.insert(id) }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                    Text(id.name)
                        .typeStyle(.body)
                        .ink()
                    Text("\(works.count) works")
                        .typeStyle(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .typeStyle(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textTertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .rowDimmed(model.rowDimming.dims(works))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("set")
        if isOpen {
            ForEach(works) {
                WorkRow(work: $0)
                    .padding(.leading, Layout.setMemberLeading - Layout.centredEdge)
                    .pageRow()
                    .itemSeparator(first: false, last: $0.id == works.last?.id && row.id == rows.last?.id)
            }
        }
    }

    private func aboutTab(_ facts: PersonFacts?) -> some View {
        return PersonAbout(facts: facts, kind: .composer) {
            LabeledContent("Name in your tags", value: composer.name)
                .ink()
                .itemSeparator(first: true, last: false)
            LabeledContent("Works", value: composer.works.count.localized())
                .ink()
                .itemSeparator(first: false, last: true)
        }
    }
}

/// Genre chips. Several chips join with "or".
private struct GenreChips: View {
    let genres: [String]
    @Binding var selection: Set<String>

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Layout.chipGap) {
                ForEach(genres, id: \.self) { genre in
                    let isOn = selection.contains(genre)
                    Button {
                        if isOn { selection.remove(genre) } else { selection.insert(genre) }
                    } label: {
                        Text(genre)
                            .typeStyle(Layout.chipLabel)
                            .lineLimit(1)
                            .foregroundStyle(isOn ? Palette.onAccent : Palette.textPrimary)
                            .padding(.horizontal, Layout.chipPadding)
                            .frame(minHeight: height)
                            .background(isOn ? Palette.accentFill : Palette.fillQuiet, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityIdentifier("genre-chip")
                }
            }
            .pagePadding()
        }
    }

    @ScaledMetric(relativeTo: .subheadline) private var height = Layout.chipHeight
}

/// What the lookup says about the tag: a pick list, a notice about a mixed surname tag, or a failure.
struct ResolutionNotice: View {
    @Environment(AppModel.self) private var model
    let tag: String

    var body: some View {
        let people = model.people
        switch people.resolution(of: .composer(tag)) {
        case .pick(let matches):
            Section {
                SectionHeading("Which composer is this?")
                ForEach(matches) { match in
                    Button {
                        Task { await people.choose(match, inPickListOf: tag) }
                    } label: {
                        // The whole row, title included, is the target: a tap anywhere on it picks the person.
                        VStack(alignment: .leading) {
                            Text(match.name).ink()
                            if let description = match.description {
                                Text(description)
                                    .typeStyle(.subheadline)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(FlatPress())
                    .accessibilityIdentifier("composer-match")
                }
                Button("None of These") { Task { await people.choose(nil, inPickListOf: tag) } }
            } footer: {
                if let note = Self.pickNote(tag: tag, matches: matches) { Text(note) }
            }
        case .mixed(let names):
            Section {
                Text(
                    L(
                        "The tag \"\(tag)\" holds works of \(names.localizedList()). Retag them with full names. Klassik does not split a tag."
                    )
                )
                .ink()
                .accessibilityIdentifier("composer-mixed")
            }
        case .person:
            if !people.loading.contains(tag), people.facts(of: .composer(tag)) == nil, people.lastError != nil {
                Section {
                    Text("Facts from Wikidata are not available now. Klassik tries again when you open this page.")
                        .foregroundStyle(Palette.textSecondary)
                }
                .listRowBackground(Color.clear)
            }
        case .unknown, nil:
            EmptyView()
        }
    }

    /// The note under the pick list. Nil: the list needs no note.
    static func pickNote(tag: String, matches: [PersonMatch]) -> String? {
        if PersonFactsStore.isSurnameOnly(tag) {
            return L("Your tag gives only \"\(tag)\" and your works do not say which composer it is.")
        }
        // Choose Composer Again lists a single hit too. One row shows no namesakes.
        guard matches.count > 1 else { return nil }
        return L("Several composers have the name \"\(tag)\" and your works do not say which one it is.")
    }
}
