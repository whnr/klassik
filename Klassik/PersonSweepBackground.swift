import BackgroundTasks
import Foundation
import TaskRegistry
import UIKit

/// The parts of a launched `BGTask` that the sweep uses.
protocol LaunchedTask: AnyObject {
    var expirationHandler: (() -> Void)? { get set }
    func setTaskCompleted(success: Bool)
}

extension BGTask: LaunchedTask {}

/// `BGTaskScheduler` behind the Swift 5 boundary of `TaskRegistry`.
private struct SystemScheduler: TaskRegistry {
    func register(
        forTaskWithIdentifier identifier: String,
        using queue: DispatchQueue?,
        launchHandler: @escaping (BGTask) -> Void
    ) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: queue, launchHandler: launchHandler)
    }
}

/// Lets the system run the Wikidata pass while Klassik is in the background. The system picks the
/// time, usually when the phone sleeps. The identifier is in `BGTaskSchedulerPermittedIdentifiers`.
enum PersonSweepBackground {
    static let identifier = "de.whnr.klassik.people"

    /// BGTask is not Sendable. The system calls its expiry handler and the code that ends it from other threads.
    private struct Box<Value>: @unchecked Sendable {
        let value: Value
    }

    /// Call once at launch, before the app finishes starting.
    @MainActor
    static func register(_ session: DeviceResetSession) {
        register(
            on: SystemScheduler(),
            run: { if let model = session.model { await model.sweepPeopleInBackground() } },
            stop: {
                guard let model = session.model else { return }
                model.sweep.expireBackgroundPass()
                model.articles.expireBackgroundPass()
                // The expiry handler can reach the main actor after the app has become active.
                if UIApplication.shared.applicationState == .active { resume(model) }
            },
            shouldSchedule: { session.model?.credentials != nil }
        )
    }

    @MainActor static func resume(_ model: AppModel) {
        model.sweep.resumeAfterBackgroundExpiry()
        model.articles.resumeAfterBackgroundExpiry()
    }

    /// The system calls the launch handler on a background queue. The handler must not inherit the main actor:
    /// Swift 6 checks that isolation on entry and traps.
    static func register<Registry: TaskRegistry>(
        on registry: Registry,
        run: @escaping @MainActor @Sendable () async -> Void,
        stop: @escaping @MainActor @Sendable () -> Void,
        shouldSchedule: @escaping @MainActor @Sendable () -> Bool = { true }
    ) where Registry.Launched: LaunchedTask {
        registry.register(forTaskWithIdentifier: identifier, using: nil) { task in
            let box = Box(value: task)
            let work = Task { @MainActor in
                await run()
                box.value.setTaskCompleted(success: true)
                if shouldSchedule() { schedule() }
            }
            task.expirationHandler = {
                work.cancel()
                Task { @MainActor in stop() }
            }
        }
    }

    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }

    /// Asks for a later run. Without network the system does not start it.
    static func schedule() {
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = .now.addingTimeInterval(15 * 60)
        BGTaskScheduler.shared.submitTaskRequest(request) { _ in }
    }
}
