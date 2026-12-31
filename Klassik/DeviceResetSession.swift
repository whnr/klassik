import Foundation
import Observation

/// Owns the model for one device lifetime. During recovery there is no model to read the old stores.
@MainActor @Observable
final class DeviceResetSession {
    enum Failure {
        case read(String)
        case delete(String)

        var title: String {
            switch self {
            case .read: L("Could Not Read Device Data")
            case .delete: L("Could Not Delete All Data")
            }
        }

        var message: String {
            switch self {
            case .read(let message), .delete(let message): message
            }
        }
    }

    private let data = DeviceDataReset()
    private(set) var model: AppModel?
    private(set) var failure: Failure?
    private var running = false

    init() {
        do {
            if try data.isPending() {
                // A background delivery can launch the app without presenting a view.
                Task { await recover() }
            } else {
                install(AppModel())
            }
        } catch {
            failure = .read(error.localizedDescription)
        }
    }

    private func install(_ fresh: AppModel) {
        fresh.requestDataReset = { [weak self] in
            guard let self else { throw CancellationError() }
            try self.deleteAll()
        }
        model = fresh
    }

    /// The caller has confirmed the loss. Failure to create the marker leaves the current model intact.
    func deleteAll() throws {
        guard !running else { return }
        try data.begin()
        let old = model
        model = nil
        running = true
        // The confirmation and the Settings page disappear during deletion.
        Task { await finish(old) }
    }

    /// Recovery at launch and a retry after an error use the same operation.
    func recover() async {
        guard model == nil, !running else { return }
        do {
            guard try data.isPending() else {
                BackgroundDownloads.shared.reopen()
                install(AppModel())
                failure = nil
                return
            }
        } catch {
            failure = .read(error.localizedDescription)
            return
        }
        running = true
        await finish(nil)
    }

    private func finish(_ old: AppModel?) async {
        failure = nil
        PersonSweepBackground.cancel()
        await old?.retire()
        await BackgroundDownloads.shared.discard()
        // A system HTTP response can arrive after its caller stops. It must not refill the URL cache.
        URLCache.shared.diskCapacity = 0
        URLCache.shared.memoryCapacity = 0
        do {
            try await data.finish()
            BackgroundDownloads.shared.reopen()
            ImageStore.reopen()
            PortraitLoader.clearPrepared()
            AccentChoice.shared.reload()
            Localization.shared.reload()
            let fresh = AppModel()
            #if DEBUG
                // A reset in the walk must show Welcome, like a reset on a listener's phone.
                fresh.didStartWalkSignIn = true
            #endif
            install(fresh)
        } catch {
            failure = .delete(error.localizedDescription)
        }
        running = false
    }
}
