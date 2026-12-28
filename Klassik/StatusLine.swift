import SwiftUI

/// What the one status line of Library and Chronology says. A sync and a lookup share the line: the sync goes first,
/// and the lookup has the line again when the sync leaves it.
enum StatusLineContent: Equatable {
    /// `isSpoken` is false while the count goes up, because VoiceOver does not read each count.
    case sync([String], isRunning: Bool, isSpoken: Bool)
    case lookup(LookupJob)
    case background
    case syncedWithBackground
    case offline(OfflineState)

    @MainActor static func of(
        sync phase: PullSync.Phase, step: Library.SyncStep?, received: Int, lookup: LookupJob?, offline: OfflineState,
        firstPass: Bool = false
    ) -> StatusLineContent? {
        if offline.isOffline { return .offline(offline) }
        if phase == .done(background: true) {
            return .syncedWithBackground
        }
        let lines = PullSync.lines(phase, step: step, received: received)
        guard lines.isEmpty else {
            return .sync(lines, isRunning: phase == .syncing, isSpoken: phase != .syncing)
        }
        return lookup.map(StatusLineContent.lookup) ?? (firstPass ? .background : nil)
    }

    var opensDetail: Bool {
        switch self {
        case .lookup, .background, .syncedWithBackground: true
        case .sync, .offline: false
        }
    }

    fileprivate var mark: StatusMark? {
        switch self {
        case .sync(_, let isRunning, _): isRunning ? .spinner : nil
        case .lookup(let job): job.isWaiting ? .pause : .spinner
        case .background, .syncedWithBackground: .spinner
        case .offline: .offline
        }
    }
}

/// The status pill under the page title. Its ground stays while the words and mark change.
struct StatusLine: View {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    var showsOffline = true
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showsDetail = false

    var body: some View {
        let content = model.statusLine
        let visible = content != nil && (showsOffline || !model.offline.isOffline)
        Group {
            if visible, let content {
                StatusGround(
                    mark: content.mark, openDetail: content.opensDetail ? { showsDetail = true } : nil,
                    spaceFor: lookupSpace(content)
                ) {
                    switch content {
                    case .sync(let lines, _, let isSpoken):
                        Text(verbatim: lines.joined(separator: " "))
                            .accessibilityHidden(!isSpoken)
                    case .lookup(let job):
                        Text(detailWords(waiting: job.isWaiting))
                    case .background:
                        Text(detailWords(waiting: false))
                    case .syncedWithBackground:
                        Text(detailWords(waiting: false, synced: true))
                    case .offline(let offline):
                        OfflineChoiceText(offline: offline)
                    }
                }
                .padding(.top, top)
                .padding(.bottom, bottom)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(.inPlace, value: visible)
        .sheet(isPresented: $showsDetail) { LookupDetailSheet() }
    }

    private func lookupSpace(_ content: StatusLineContent) -> AttributedString? {
        guard model.lookups.isUnfinished || content == .syncedWithBackground else { return nil }
        // Keep enough room for both the sync result and the waiting state, even in a larger text size.
        return detailWords(waiting: true, synced: true)
    }

    private func detailWords(waiting: Bool, synced: Bool = false) -> AttributedString {
        let words = synced
            ? PullSync.lines(.done(background: true), step: nil, received: 0).joined(separator: " ")
            : PullSync.backgroundMessage
        return AttributedString(words + " ")
            + LinkStyle(contrast: contrast).link(
                AttributedString(waiting ? L("Waiting · Details") : L("Details")), to: nil)
    }
}

/// The whole line, at least as tall as a hit target. It reaches past a line that is less tall and moves nothing.
private struct StatusTouchArea: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: 0, dy: -max(0, Measure.hitTarget - rect.height) / 2))
    }
}

/// The ground, the mark and the type of the line, the same for a sync and a lookup.
private enum StatusMark { case spinner, pause, offline }

private struct StatusGround<Words: View>: View {
    /// Nil: nothing runs and nothing waits.
    let mark: StatusMark?
    let openDetail: (() -> Void)?
    let spaceFor: AttributedString?
    @ViewBuilder let words: Words
    @ScaledMetric(relativeTo: .footnote) private var markSize = Layout.statusMarkEm * TypeStyle.footnote.size
    @ScaledMetric(relativeTo: .footnote) private var lineHeight =
        TypeStyle.footnote.size * TypeStyle.footnote.lineHeight

    var body: some View {
        Group {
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
                if let spaceFor {
                    Text(spaceFor)
                        .hidden()
                        .accessibilityHidden(true)
                }
                words
            }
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

/// The four jobs of the first pass, each with done and total, and what the waiting ones wait for.
private struct LookupDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let reading = model.lookupReading
        // Not `GroupedPageList`: its ground and rows have the colours of a page, not of a sheet.
        List {
            Section {
                ForEach(reading?.jobs ?? []) { LookupJobRow(job: $0) }
                let summary = model.enrichment.summary(of: model.library.index)
                LabeledContent {
                    Text(L("\(summary.dated) of \(summary.works)"))
                        .typeStyle(.subheadline)
                        .monospacedDigit()
                } label: {
                    Text("Works with a known composition year")
                        .typeStyle(.body)
                }
                .labeledContentStyle(TrailingValue(alignment: .center))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("Works with a known composition year"))
                .accessibilityValue(L("\(summary.dated) of \(summary.works)"))
                .accessibilityIdentifier("lookup-years")
            } footer: {
                Text(footer(waits: reading?.waits ?? []))
            }
            .listRowBackground(Rectangle().fill(Palette.backgroundRow))
        }
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .safeAreaInset(edge: .top, spacing: 0) {
            SheetHead(title: L("In the Background"), done: { dismiss() })
                .background(Palette.backgroundElevated)
        }
        .systemSheet([.medium, .large])
    }

    private func footer(waits: [LookupJob.Wait]) -> String {
        let purpose = L(
            "Klassik looks up dates, biographies and pictures, and loads your covers. Pages fill in as they arrive.")
        let dates = L("Composition years come from MusicBrainz, missing ones from Wikidata.")
        return ([purpose, dates] + waits.map(\.reason)).joined(separator: " ")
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
