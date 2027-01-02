import SwiftUI

/// What the one status line of Library and Chronology says. A sync and a lookup share the line: the sync goes first,
/// and the lookup has the line again when the sync leaves it.
enum StatusLineContent: Equatable {
    /// `isSpoken` is false while the count goes up, because VoiceOver does not read each count.
    case sync([String], isRunning: Bool, isSpoken: Bool)
    case lookup(LookupJob)
    case result(failed: Bool)
    case offline(OfflineState)

    @MainActor static func of(
        sync phase: PullSync.Phase, step: Library.SyncStep?, received: Int, lookup: LookupJob?, offline: OfflineState
    ) -> StatusLineContent? {
        if offline.isOffline { return .offline(offline) }
        if case .failed = phase { return .result(failed: true) }
        if case .done = phase { return .result(failed: false) }
        let lines = PullSync.lines(phase, step: step, received: received)
        guard lines.isEmpty else {
            return .sync(lines, isRunning: phase == .syncing, isSpoken: phase != .syncing)
        }
        return lookup.map(StatusLineContent.lookup)
    }

    var opensDetail: Bool {
        switch self {
        case .lookup, .result: true
        case .sync, .offline: false
        }
    }

    var mark: StatusMark? {
        switch self {
        case .sync(_, let isRunning, _): isRunning ? .spinner : nil
        case .lookup(let job): Self.mark(for: job)
        case .result: nil
        case .offline: .offline
        }
    }

    private static func mark(for job: LookupJob) -> StatusMark? {
        switch job.state {
        case .idle: nil
        case .running: .spinner
        case .waiting: .pause
        }
    }

    @MainActor var detailMessage: String {
        switch self {
        case .lookup(let job):
            if case .waiting(let wait) = job.state { return wait.line }
            return PullSync.backgroundMessage
        case .result(let failed):
            return failed ? L("Sync failed.") : L("Synced just now.")
        default: return ""
        }
    }

    var appearance: Appearance {
        switch self {
        case .sync(_, let running, _): running ? .syncing : .result
        case .lookup(let job): job.isWaiting ? .waiting : .lookup
        case .result: .result
        case .offline: .offline
        }
    }

    // Measure real alternatives at the available width so the row stays still as the words change.
    @MainActor static var reserve: [String] {
        let waits: [LookupJob.Wait] = [.metered, .wikidata, .musicBrainz, .workDates, .lowData, .server]
        let details = " " + L("Details")
        var texts = [
            PullSync.backgroundMessage + details,
            L("Synced just now.") + details,
            L("Sync failed.") + details,
            PullSync.lines(.syncing, step: .reading, received: 0).joined(separator: " "),
            PullSync.lines(.syncing, step: .applyingFilter, received: 0).joined(separator: " "),
            PullSync.lines(.syncing, step: .saving, received: 0).joined(separator: " "),
        ]
        for wait in waits {
            texts.append(wait.line + details)
        }
        for cause in [OfflineState.Cause.noNetwork, .serverDoesNotAnswer, .chosen] {
            let offline = OfflineState.offline(cause)
            texts.append((offline.line ?? "") + " " + offline.action)
        }
        return Array(Set(texts)).sorted()
    }

    enum Source: CaseIterable, Hashable {
        case wikidata, musicBrainz, server

        var jobs: [LookupJob.Kind] {
            switch self {
            case .wikidata: [.composers, .performers, .workDates]
            case .musicBrainz: [.works]
            case .server: [.covers]
            }
        }
    }

    /// The source that needs an explanation stands first: the server after a failed sync, else what the lookups wait for.
    func sources(lookup: LookupJob?) -> [Source] {
        let first: Source?
        if self == .result(failed: true) {
            first = .server
        } else if let lookup, lookup.isWaiting {
            first = Source.allCases.first { $0.jobs.contains(lookup.kind) }
        } else {
            first = nil
        }
        guard let first else { return Source.allCases }
        return [first] + Source.allCases.filter { $0 != first }
    }

    enum Appearance: Hashable { case syncing, result, waiting, lookup, offline }
}

/// The status pill under the page title. Its ground stays while the words and mark change.
struct StatusLine: View {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    var showsOffline = true
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var detail: LookupDetail?

    var body: some View {
        let content = model.statusLine
        let visible = content != nil && (showsOffline || content != .offline(model.displayedOffline))
        ZStack(alignment: .topLeading) {
            if visible, let content {
                StatusGround(
                    mark: content.mark, appearance: content.appearance,
                    openDetail: content.opensDetail
                        ? { detail = LookupDetail(content: content, lookup: model.lookups.job) } : nil,
                    spaceFor: StatusLineContent.reserve
                ) {
                    switch content {
                    case .sync(let lines, _, let isSpoken):
                        Text(verbatim: lines.joined(separator: " "))
                            .accessibilityHidden(!isSpoken)
                    case .lookup, .result:
                        Text(detailWords(content.detailMessage))
                            .contentTransition(.opacity)
                    case .offline(let offline):
                        OfflineChoiceText(offline: offline)
                    }
                }
                // Keep the chart and its controls available at the largest sizes. The sheet uses the full text size.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.top, top)
                .padding(.bottom, bottom)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(.inPlace, value: visible)
        .sheet(item: $detail) { LookupDetailSheet(detail: $0) }
    }

    private func detailWords(_ words: String) -> AttributedString {
        AttributedString(words + " ")
            + LinkStyle(contrast: contrast).link(AttributedString(L("Details")), to: nil)
    }
}

/// The whole line, at least as tall as a hit target. It reaches past a line that is less tall and moves nothing.
private struct StatusTouchArea: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: 0, dy: -max(0, Measure.hitTarget - rect.height) / 2))
    }
}

/// The ground, the mark and the type of the line, the same for a sync and a lookup.
enum StatusMark: Equatable { case spinner, pause, offline }

private struct StatusGround<Words: View>: View {
    /// Nil: nothing runs and nothing waits.
    let mark: StatusMark?
    let appearance: StatusLineContent.Appearance
    let openDetail: (() -> Void)?
    let spaceFor: [String]
    @ViewBuilder let words: Words
    @ScaledMetric(relativeTo: .footnote) private var markSize = Layout.statusMarkEm * TypeStyle.footnote.size
    @ScaledMetric(relativeTo: .footnote) private var lineHeight =
        TypeStyle.footnote.size * TypeStyle.footnote.lineHeight

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let openDetail {
                Button(action: openDetail) { row.contentShape(StatusTouchArea()) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lookup-line")
            } else {
                row
            }
        }
        .background(Palette.fillQuiet, in: .rect(cornerRadius: Layout.statusCorner))
    }

    private var row: some View {
        HStack(alignment: .top, spacing: Layout.statusGap) {
            Group {
                switch mark {
                case .spinner?: StatusSpinner(size: markSize)
                case .pause?: Image(systemName: "pause.circle")
                case .offline?: Image(systemName: "wifi.slash")
                case nil: Color.clear
                }
            }
            .frame(width: markSize, height: lineHeight)
            .accessibilityHidden(true)
            ZStack(alignment: .topLeading) {
                ForEach(spaceFor, id: \.self) { text in
                    Text(verbatim: text)
                        .hidden()
                        .accessibilityHidden(true)
                }
                words
                    .id(appearance)
                    .transition(.opacity)
            }
            .motion(.inPlace, value: appearance)
            .multilineTextAlignment(.leading)
            .keepsEveryLine()
        }
        .typeStyle(Layout.statusLine)
        .foregroundStyle(Palette.textSecondary)
        .padding(.vertical, Layout.statusVertical)
        .padding(.horizontal, Layout.statusHorizontal)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The system spinner at the size of the text. iOS decides how it turns under Reduce Motion.
private struct StatusSpinner: View {
    /// The side of the small system spinner, which has one size at every text size.
    private static let systemSide: CGFloat = 20
    let size: CGFloat
    /// A list row that scrolls back in shows its spinner without motion or not at all, so each visit makes a new one.
    @State private var visit = 0

    var body: some View {
        ProgressView()
            .controlSize(.small)
            .tint(Palette.textSecondary)
            .id(visit)
            .scaleEffect(size / Self.systemSide)
            .onAppear { visit += 1 }
    }
}

/// What the pill said at the tap. The open sheet keeps its order of sources while the pill goes on.
private struct LookupDetail: Identifiable {
    let id = UUID()
    let syncFailed: Bool
    let sources: [StatusLineContent.Source]

    init(content: StatusLineContent, lookup: LookupJob?) {
        syncFailed = content == .result(failed: true)
        sources = content.sources(lookup: lookup)
    }
}

/// The jobs of the first pass, each with done and total, and what the waiting ones wait for.
private struct LookupDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let detail: LookupDetail

    var body: some View {
        let jobs = model.lookupReading?.jobs ?? []
        // The list uses the colours of a sheet.
        List {
            ForEach(detail.sources, id: \.self) { source in
                let group = jobs.filter { source.jobs.contains($0.kind) }
                Section {
                    ForEach(group) { LookupJobRow(job: $0) }
                } header: {
                    switch source {
                    case .wikidata:
                        Text("Wikidata").accessibilityIdentifier("lookup-wikidata")
                    case .musicBrainz:
                        Text("MusicBrainz").accessibilityIdentifier("lookup-musicbrainz")
                    case .server:
                        Text("Your Server").accessibilityIdentifier("lookup-server")
                    }
                } footer: {
                    Text(footer(for: source, jobs: group))
                }
                .listRowBackground(Rectangle().fill(Palette.backgroundRow))
            }
        }
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .safeAreaInset(edge: .top, spacing: 0) {
            SheetHead(title: L("In the Background"), done: { dismiss() })
                .background(Palette.backgroundElevated)
        }
        .systemSheet([.medium, .large])
    }

    private func footer(for source: StatusLineContent.Source, jobs: [LookupJob]) -> String {
        var words = waits(for: jobs)
        switch source {
        case .wikidata:
            words += serviceWait(for: .wikidata) + peopleWait
        case .musicBrainz:
            let summary = model.enrichment.summary(of: model.library.index)
            words += serviceWait(for: .musicBrainz)
            words += [
                L("\(summary.dated) of \(summary.works) works have a composition year so far."),
                L("Composition years come from MusicBrainz, missing ones from Wikidata."),
            ]
        case .server:
            if detail.syncFailed {
                words.append(L("The last sync failed. The library on this iPhone is unchanged."))
            }
        }
        return words.joined(separator: " ")
    }

    private var peopleWait: [String] {
        guard !model.immediateOffline.isOffline, case .paused(.slowDown(let until)) = model.sweep.state
        else { return [] }
        return [L("Paused: Wikidata asked for a pause. Klassik tries again \(until.localizedRelative()).")]
    }

    private func serviceWait(for source: Enrichment.Source) -> [String] {
        guard !model.immediateOffline.isOffline, let wait = model.enrichment.serviceWait(for: source) else { return [] }
        return [wait]
    }

    private func waits(for jobs: [LookupJob]) -> [String] {
        LookupReading(jobs: jobs).waits.map(\.reason).reduce(into: []) { words, reason in
            if !words.contains(reason) { words.append(reason) }
        }
    }
}

private struct LookupJobRow: View {
    let job: LookupJob

    var body: some View {
        LabeledContent {
            Text(verbatim: job.trail)
                .typeStyle(.subheadline)
                .monospacedDigit()
        } label: {
            VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                Text(verbatim: job.title)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                ProgressView(value: job.share)
            }
        }
        .labeledContentStyle(TrailingValue(alignment: .center))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(job.title)
        .accessibilityValue(job.trail)
        .accessibilityIdentifier("lookup-job")
    }
}
