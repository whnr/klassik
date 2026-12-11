import Observation
import SwiftUI

/// The line that a pull on the Library tab shows. It names each step of the full
/// sync while it runs, then says that the sync is done and names the background pass that runs, then closes.
/// Only a pull starts it: a sync that starts on its own stays quiet.
@MainActor @Observable
final class PullSync {
    enum Pass: CaseIterable, Sendable { case covers, people, works }

    enum Phase: Equatable {
        case idle
        /// The sync runs. The step and the count come from the library.
        case syncing
        /// The sync is saved. The pass is the background pass that runs, if one does.
        case done(Pass?)
        case failed(String)
    }

    /// A background pass: whether it has work now, and how to wait for its end.
    struct Source {
        var kind: Pass
        var isRunning: @MainActor () -> Bool
        var finish: @MainActor () async -> Void
    }

    private(set) var phase = Phase.idle

    /// The done line stays at least this long after the sync, so that a listener can read it when no pass has work or
    /// the passes end at once.
    nonisolated static let doneHold = Duration.seconds(2)
    @ObservationIgnored var hold = PullSync.doneHold

    /// VoiceOver hears the done and the failed line, not each count.
    @ObservationIgnored var announce: @MainActor (String) -> Void = { text in
        AccessibilityNotification.Announcement(text).post()
    }
    @ObservationIgnored private var closing: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    /// The texts of the line, one for each row. The catalog holds each whole text, so a language can order it.
    static func lines(_ phase: Phase, step: Library.SyncStep?, received: Int) -> [String] {
        switch phase {
        case .idle: []
        case .syncing:
            switch step {
            case nil, .reading?: [L("Syncing… \(received) tracks")]
            case .applyingRules?: [L("Applying the classical rules…")]
            case .saving?: [L("Saving the library on this iPhone…")]
            }
        case .done(let pass):
            [L("Synced just now.")] + (pass.map { [$0.text] } ?? [])
        case .failed(let error):
            [L("Sync failed: \(error)"), L("The library on this iPhone stays as it was.")]
        }
    }

    /// Runs the sync for a pull and returns when the library is saved, as the system control closes then. The
    /// background passes go on in a task that a new pull ends.
    func pull(library: Library, sync: @MainActor () async -> Void, passes: @MainActor () -> [Source]) async {
        closing?.cancel()
        generation += 1
        let current = generation
        defer {
            if Task.isCancelled, generation == current {
                closing?.cancel()
                phase = .idle
            }
        }
        library.syncStarted = { [weak self] in
            guard let self, case .failed = self.phase else { return }
            self.phase = .idle
        }
        phase = .syncing
        await sync()
        guard !Task.isCancelled, generation == current else { return }
        // A sync that started on its own runs already. The pull shows its steps and starts no second one.
        while library.isSyncing {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            guard !Task.isCancelled, generation == current else { return }
        }
        if let error = library.syncFailure {
            phase = .failed(error)
            announce(Self.lines(phase, step: nil, received: 0).joined(separator: " "))
            return
        }
        phase = .done(nil)
        announce(L("Synced just now."))
        let passes = passes()
        closing = Task { await background(passes) }
    }

    /// Names each pass that has work, one at a time, then closes the line.
    private func background(_ passes: [Source]) async {
        let clock = ContinuousClock()
        let saved = clock.now
        await Task.yield()
        for pass in passes where pass.isRunning() {
            guard !Task.isCancelled else { return }
            phase = .done(pass.kind)
            await pass.finish()
            guard !Task.isCancelled else { return }
        }
        let rest = hold - (clock.now - saved)
        if rest > .zero { try? await Task.sleep(for: rest) }
        guard !Task.isCancelled else { return }
        withAnimation(Motion.inPlace.animation(reduceMotion: UIAccessibility.isReduceMotionEnabled)) { phase = .idle }
    }
}

extension PullSync.Pass {
    fileprivate var text: String {
        switch self {
        case .covers: L("In the background: loading covers…")
        case .people: L("In the background: looking up people on Wikidata…")
        case .works: L("In the background: looking up works on MusicBrainz…")
        }
    }
}

/// The line above the large title: centered, footnote, secondary.
struct PullSyncLine: View {
    let status: PullSync
    let library: Library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let phase = status.phase
        let lines = PullSync.lines(phase, step: library.syncStep, received: library.received)
        if !lines.isEmpty {
            VStack(spacing: 0) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .typeStyle(Layout.pullSyncLine)
            .foregroundStyle(Palette.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .keepsEveryLine()
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(Layout.edges(side: .standard, timeline: false))
            // VoiceOver reads the done and the failed line, not each count.
            .accessibilityHidden(phase == .syncing)
            .transition(.opacity)
        }
    }
}
