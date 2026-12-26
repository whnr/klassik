import Observation
import SwiftUI

/// The line that a pull on the Library tab shows. It names each step of the full
/// sync while it runs, then briefly says that other info syncs in the background.
/// Only a pull starts it: a sync that starts on its own stays quiet.
@MainActor @Observable
final class PullSync {
    enum Phase: Equatable {
        case idle
        /// The sync runs. The step and the count come from the library.
        case syncing
        /// The sync is saved. Other info can continue to sync after the line closes.
        case done(background: Bool)
        case failed(String)
    }

    private(set) var phase = Phase.idle

    /// Keep the result readable without waiting for background work to finish.
    nonisolated static let doneHold = Duration.seconds(5)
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
            case .applyingFilter?: [L("Applying the classical filter…")]
            case .saving?: [L("Saving the library on this iPhone…")]
            }
        case .done(let background):
            [L("Synced just now.")] + (background ? [L("Other info syncs in the background…")] : [])
        case .failed(let error):
            [L("Sync failed: \(error)"), L("The library on this iPhone stays as it was.")]
        }
    }

    /// Runs the sync for a pull and returns when the library is saved, as the system control closes then. The
    /// background work continues after the line closes.
    func pull(
        library: Library, sync: @MainActor () async -> Void, background: @MainActor () async -> Bool,
        offline: @MainActor () -> Bool = { false }
    ) async {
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
            guard !offline() else {
                phase = .idle
                return
            }
            phase = .failed(error)
            announce(Self.lines(phase, step: nil, received: 0).joined(separator: " "))
            return
        }
        let isRunning = await background()
        guard !Task.isCancelled, generation == current else { return }
        phase = .done(background: isRunning)
        announce(Self.lines(phase, step: nil, received: 0).joined(separator: " "))
        closing = Task { await close() }
    }

    func reset() {
        closing?.cancel()
        generation += 1
        phase = .idle
    }

    private func close() async {
        try? await Task.sleep(for: hold)
        guard !Task.isCancelled else { return }
        withAnimation(Motion.inPlace.animation(reduceMotion: UIAccessibility.isReduceMotionEnabled)) { phase = .idle }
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
