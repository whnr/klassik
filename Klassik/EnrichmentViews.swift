import SwiftUI

/// The same source and whole-library count in each lookup label.
enum LookupStatus {
    static func retryText(source: Enrichment.Source, failed: Bool, until: Date) -> String {
        let time = until.localized(date: .omitted, time: .standard)
        return failed
            ? L("\(source.title) is unavailable. Klassik tries again at \(time).")
            : L("\(source.title) is busy. Klassik tries again at \(time).")
    }

    static func text(_ progress: Enrichment.Progress) -> String {
        if progress.source == .wikidata {
            return L("Checked dates for \(progress.done) of \(progress.total) works in Wikidata.")
        }
        return L("Checked \(progress.done) of \(progress.total) works in MusicBrainz.")
    }
}

/// Data Enrichment: how far the lookups in MusicBrainz, Wikidata and Wikipedia got, the works that need the
/// listener, and the fallback language of the fetched texts.
struct EnrichmentStatusView: View {
    @Environment(AppModel.self) private var model

    private var fallbackSetting: Binding<TextFallback> {
        Binding(get: { Localization.shared.fallbackSetting }, set: { Localization.shared.select(fallback: $0) })
    }

    var body: some View {
        let enrichment = model.enrichment
        let index = model.library.index
        let summary = enrichment.summary(of: index)
        // A menu picker keeps the tint that it got when it was made. A new identity for each family remakes it.
        let family = AccentChoice.shared.family
        PageForm {
            Section {
                if let count = enrichment.count, let dates = enrichment.wikidataCount {
                    if enrichment.progress != nil {
                        ProgressView(value: Double(count.done), total: Double(max(count.total, 1))) {
                            Text(LookupStatus.text(.init(done: count.done, total: count.total)))
                        }
                        .accessibilityIdentifier("lookup-progress")
                        ProgressView(value: Double(dates.done), total: Double(max(dates.total, 1))) {
                            Text(LookupStatus.text(.init(done: dates.done, total: dates.total, source: .wikidata)))
                        }
                        .accessibilityIdentifier("work-dates-progress")
                    } else {
                        LabeledContent("Works checked in MusicBrainz", value: L("\(count.done) of \(count.total)"))
                            .ink()
                            .accessibilityIdentifier("lookup-progress")
                        LabeledContent("Work dates checked in Wikidata", value: L("\(dates.done) of \(dates.total)"))
                            .ink()
                            .accessibilityIdentifier("work-dates-progress")
                    }
                }
                let waits = enrichment.serviceWaits
                if model.connection.dataMode == .offline {
                    Label("Paused: no suitable connection", systemImage: "pause.circle")
                        .foregroundStyle(Palette.textPrimary)
                } else if !waits.isEmpty {
                    Label(waits.joined(separator: "\n"), systemImage: "pause.circle")
                        .foregroundStyle(Palette.textPrimary)
                } else if let error = enrichment.lastError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Palette.textPrimary)
                } else if enrichment.progress == nil {
                    LabeledContent("Status", value: enrichment.hasAllDates ? L("Up to date") : L("Waiting"))
                        .ink()
                }
                LabeledContent("Requests Since Start", value: enrichment.requests.localized())
                    .ink()
                Button("Look Up Missing Again", systemImage: "arrow.clockwise") {
                    Task { await enrichment.lookUpMissingAgain(index) }
                }
                .disabled(enrichment.isBusy)
            } header: {
                Text("Lookup")
            } footer: {
                Text(
                    "Composition years come from MusicBrainz, missing ones from Wikidata. Chronology and the work pages show them."
                )
                .accessibilityIdentifier("lookup-purpose")
            }

            Section("Works with a WORK Tag") {
                LabeledContent("Works", value: summary.works.localized())
                    .ink()
                LabeledContent("Linked to MusicBrainz", value: summary.linked.localized())
                    .ink()
                    .accessibilityIdentifier("linked-count")
                LabeledContent("With a Year", value: summary.dated.localized())
                    .ink()
                NavigationLink(value: Page.worksToConfirm) {
                    LabeledContent("To Confirm", value: summary.toConfirm.count.localized())
                        .ink()
                }
                .disabled(summary.toConfirm.isEmpty)
                .accessibilityIdentifier("to-confirm")
                NavigationLink(value: Page.worksWithoutMatch) {
                    LabeledContent("No Match", value: summary.unmatched.count.localized())
                        .ink()
                }
                .disabled(summary.unmatched.isEmpty)
                if summary.pending > 0 {
                    LabeledContent("Not Looked Up Yet", value: summary.pending.localized())
                        .ink()
                }
            }

            PeopleSection(sweep: model.sweep, checked: model.people.cache.checked.count)

            Section {
                Picker("Fallback Language", selection: fallbackSetting) {
                    ForEach(TextFallback.all) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("text-fallback")
                .id(family)
            } footer: {
                Text(
                    "For descriptions and biographies that do not exist in the app language. Off hides them. Change the app language in the iOS Settings app, under Klassik."
                )
            }
        }
        .pageTitle(L("Data Enrichment"))
    }
}

/// How far the Wikidata pass over the persons of the library got (ADR 0042).
struct PeopleSection: View {
    let sweep: PersonSweep
    let checked: Int

    var body: some View {
        Section {
            switch sweep.state {
            case .running(let done, let total):
                ProgressView(value: Double(done), total: Double(max(total, 1))) {
                    Text("Looking up \(done) of \(total) people")
                }
                .accessibilityIdentifier("people-progress")
            case .paused(.connection):
                Label("Paused: no suitable connection", systemImage: "pause.circle")
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityIdentifier("people-paused")
            case .paused(.slowDown(let until)):
                let retry = until.localizedRelative()
                Label(
                    "Paused: Wikidata asked for a pause. Klassik tries again \(retry).", systemImage: "pause.circle"
                )
                .foregroundStyle(Palette.textPrimary)
                .accessibilityIdentifier("people-paused")
            case .upToDate:
                LabeledContent("Status", value: L("Up to date"))
                    .ink()
                    .accessibilityIdentifier("people-status")
            case .idle:
                LabeledContent("Status", value: L("Waiting"))
                    .ink()
                    .accessibilityIdentifier("people-status")
            }
            LabeledContent("People Checked", value: checked.localized())
                .ink()
            if sweep.newCount > 0 {
                LabeledContent("New", value: sweep.newCount.localized())
                    .ink()
            }
            if sweep.dueCount > 0 {
                LabeledContent("Due for a New Check", value: sweep.dueCount.localized())
                    .ink()
            }
        } header: {
            Text("People from Wikidata")
        } footer: {
            Text(
                "Biographies come from Wikipedia, pictures from Wikimedia Commons. Klassik checks people again from time to time. It does not use mobile data for this."
            )
        }
    }
}

/// Works that need a look, each opening its dates and sources.
struct WorkListView: View {
    let title: String
    let works: [WorkIndex.Work]

    var body: some View {
        PageList {
            ForEach(works) { work in
                NavigationLink(value: Page.sources(work: work.id)) {
                    VStack(alignment: .leading) {
                        Text(work.title)
                        Text(work.composer)
                            .typeStyle(.subheadline)
                            .foregroundStyle(Palette.textSecondary)
                    }
                    .ink()
                }
                .accessibilityIdentifier("status-work")
                .itemSeparator(first: work.id == works.first?.id, last: work.id == works.last?.id)
            }
        }
        .pageTitle(title)
    }
}
