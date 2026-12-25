import SwiftUI

/// What the one status line of Library and Chronology says. A sync and a lookup share the line: the sync goes first,
/// and the lookup has the line again when the sync leaves it.
enum StatusLineContent: Equatable {
    /// `isSpoken` is false while the count goes up, because VoiceOver does not read each count.
    case sync([String], isRunning: Bool, isSpoken: Bool)
    case lookup(LookupJob)

    /// Changes only when a line comes, goes or passes to the other kind of work, so that a new count moves nothing.
    enum Place: Equatable { case sync, lookup }

    var place: Place {
        switch self {
        case .sync: .sync
        case .lookup: .lookup
        }
    }

    /// Offline, the offline line has the place, because everything waits then.
    @MainActor static func of(
        sync phase: PullSync.Phase, step: Library.SyncStep?, received: Int, lookup: LookupJob?, isOffline: Bool
    ) -> StatusLineContent? {
        guard !isOffline else { return nil }
        let lines = PullSync.lines(phase, step: step, received: received)
        guard lines.isEmpty else {
            return .sync(
                lines, isRunning: phase == .syncing || phase == .done(background: true),
                isSpoken: phase != .syncing)
        }
        return lookup.map(StatusLineContent.lookup)
    }
}

/// The status line under the page title, at the left edge: a mark on the left of the words, on a quiet ground. It
/// takes no height while there is nothing to say. A tap on the lookup line opens the four jobs.
struct StatusLine: View {
    /// The gaps around the line. They belong to its touch area, and go with the line.
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showsDetail = false

    var body: some View {
        let content = model.statusLine
        // The old and the new line lie over each other while one fades into the other, so the page does not move.
        ZStack(alignment: .topLeading) {
            switch content {
            case .sync(let lines, let isRunning, let isSpoken)?:
                StatusGround(mark: isRunning ? .spinner : nil) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(lines, id: \.self) { Text($0) }
                    }
                }
                .padding(.top, top)
                .padding(.bottom, bottom)
                .accessibilityHidden(!isSpoken)
                .transition(.opacity)
            case .lookup(let job)?:
                Button {
                    showsDetail = true
                } label: {
                    StatusGround(mark: job.isWaiting ? .pause : .spinner) { Text(words(of: job)) }
                        .padding(.top, top)
                        .padding(.bottom, bottom)
                        .contentShape(StatusTouchArea())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lookup-line")
                .transition(.opacity)
            case nil: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(.inPlace, value: content?.place)
        .sheet(isPresented: $showsDetail) { LookupDetailSheet() }
    }

    private func words(of job: LookupJob) -> AttributedString {
        AttributedString(job.line + " ") + LinkStyle(contrast: contrast).link(AttributedString(L("Details")), to: nil)
    }
}

/// The whole line, at least as tall as a hit target. It reaches past a line that is less tall and moves nothing.
private struct StatusTouchArea: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: 0, dy: -max(0, Measure.hitTarget - rect.height) / 2))
    }
}

/// The ground, the mark and the type of the line, the same for a sync and a lookup.
private struct StatusGround<Words: View>: View {
    enum Mark { case spinner, pause }

    /// Nil: nothing runs and nothing waits.
    let mark: Mark?
    @ViewBuilder let words: Words
    @ScaledMetric(relativeTo: .footnote) private var markSize = Layout.statusMarkEm * TypeStyle.footnote.size
    @ScaledMetric(relativeTo: .footnote) private var lineHeight =
        TypeStyle.footnote.size * TypeStyle.footnote.lineHeight

    var body: some View {
        HStack(alignment: .top, spacing: Layout.statusGap) {
            if let mark {
                Group {
                    switch mark {
                    case .spinner: StatusSpinner(size: markSize)
                    case .pause: Image(systemName: "pause.circle")
                    }
                }
                // As tall as the first line of the words.
                .frame(width: markSize, height: lineHeight)
                .accessibilityHidden(true)
            }
            words
                .multilineTextAlignment(.leading)
                .keepsEveryLine()
        }
        .typeStyle(Layout.statusLine)
        .foregroundStyle(Palette.textSecondary)
        .padding(.vertical, Layout.statusVertical)
        .padding(.horizontal, Layout.statusHorizontal)
        .background(Palette.fillQuiet, in: .rect(cornerRadius: Layout.statusCorner))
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
        GroupedPageList {
            Section {
                ForEach(reading?.jobs ?? []) { LookupJobRow(job: $0) }
            } footer: {
                Text(footer(waits: reading?.waits ?? []))
            }
        }
        .environment(\.pageHeading, "")
        .safeAreaInset(edge: .top, spacing: 0) {
            SheetHead(title: L("In the Background"), done: { dismiss() })
                .background(Palette.backgroundGrouped)
        }
        .systemSheet([.medium, .large], background: Palette.backgroundGrouped)
    }

    private func footer(waits: [LookupJob.Wait]) -> String {
        let purpose = L(
            "Klassik looks up dates, biographies and pictures, and loads your covers. Pages fill in as they arrive.")
        return ([purpose] + waits.map(\.reason)).joined(separator: " ")
    }
}

private struct LookupJobRow: View {
    let job: LookupJob

    /// A job without any work is done, so its bar is full.
    private var share: Double {
        if job.isDone { return 1 }
        guard let count = job.count else { return 0 }
        return Double(count.done) / Double(count.total)
    }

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
                ProgressView(value: share)
            }
        }
        .labeledContentStyle(TrailingValue(alignment: .center))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(job.title)
        .accessibilityValue(job.trail)
        .accessibilityIdentifier("lookup-job")
    }
}
