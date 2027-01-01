import Foundation
import Network
import Observation
import Synchronization

/// How much music the app may prepare without a request (ADR 0060). Download speed never changes it.
enum DataMode: Equatable, Sendable {
    /// Wi-Fi or another path that is not cellular, expensive or constrained: whole works.
    case normal
    /// Cellular, an expensive path, Low Data Mode or Low Power Mode: one following track only.
    case constrained
    /// No network: existing files only.
    case offline

    static func of(satisfied: Bool, constrained: Bool, cellular: Bool, lowPower: Bool) -> DataMode {
        if !satisfied { return .offline }
        return constrained || cellular || lowPower ? .constrained : .normal
    }
}

/// The one owner of the network path, Stay Offline and the last trouble with the server. It says whether requests
/// may go, which data mode holds and why Klassik is offline. `ServerTrouble` says what an error means.
@MainActor @Observable
final class ServerConnection {
    /// What the system says about the network and the battery. Until the first report, the network counts as good.
    struct Network: Equatable, Sendable {
        var satisfied = true
        var constrained = false
        var cellular = false
        var expensive = false
        var lowPower = false

        var dataMode: DataMode {
            DataMode.of(
                satisfied: satisfied, constrained: constrained, cellular: cellular || expensive, lowPower: lowPower)
        }
    }

    /// Stay Offline: Klassik does not try the server until the listener turns it off, also after a restart.
    var staysOffline: Bool {
        didSet {
            guard staysOffline != oldValue else { return }
            let stays = staysOffline
            defaults.set(stays, forKey: Setting.staysOffline.rawValue)
            choice.withLock { $0 = stays }
            dataModeChanged(from: oldValue ? .offline : network.dataMode)
            updatePresentation()
            onChoice?()
        }
    }
    private(set) var network = Network()
    /// What the last request said about the server. Nil after an answer.
    private(set) var trouble: ServerTrouble?
    /// Why music stopped loading from the server. It goes with the next sound (ADR 0060).
    private(set) var playbackTrouble: ServerTrouble?

    /// A report of the system or a new choice, with the data mode before it. It also comes when the mode stays.
    @ObservationIgnored var onDataMode: ((_ old: DataMode) -> Void)?
    /// A new network path. The data mode is already the new one.
    @ObservationIgnored var onPath: (() -> Void)?
    @ObservationIgnored var onChoice: (() -> Void)?
    /// The first answer after no answer. A stream that fails beside good answers must not start again at each one.
    @ObservationIgnored var onAnswer: (() -> Void)?

    /// Requests read the choice outside the main actor.
    private nonisolated let choice = Mutex(false)
    private let defaults: UserDefaults
    private let sleep: @MainActor (Duration) async throws -> Void
    /// The common state for the offline line, row dimming and controls.
    private(set) var displayedOffline = OfflineState.online
    @ObservationIgnored private var pendingOffline: (state: OfflineState, task: Task<Void, Never>)?
    @ObservationIgnored private var isInBackground = false
    @ObservationIgnored private var troubleWithoutPath = false
    @ObservationIgnored private var monitor: NetworkMonitor?

    init(
        defaults: UserDefaults = .standard,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.defaults = defaults
        self.sleep = sleep
        let stays = defaults.bool(forKey: Setting.staysOffline.rawValue)
        staysOffline = stays
        choice.withLock { $0 = stays }
        if stays { displayedOffline = .offline(.chosen) }
    }

    /// Follows the network of the device. Without it, the network stays as `networkChanged` last set it.
    func follow() {
        monitor = NetworkMonitor { [weak self] network, pathChanged in
            self?.networkChanged(to: network, pathChanged: pathChanged)
        }
    }

    func retire() {
        onDataMode = nil
        onPath = nil
        onChoice = nil
        onAnswer = nil
        monitor = nil
        cancelPendingOffline()
        choice.withLock { $0 = true }
    }

    // MARK: What the app may do

    /// Only the choice stops a request. Without a network a request fails by itself and leaves its trouble.
    nonisolated var allowsRequests: Bool { choice.withLock { !$0 } }

    /// What the network and the choice allow together.
    var dataMode: DataMode { staysOffline ? .offline : network.dataMode }

    /// What read-ahead may prepare: nothing while Klassik is offline, whatever the cause.
    var readAheadMode: DataMode { immediateOffline.isOffline ? .offline : dataMode }

    /// Whether the network suits a long run of small requests: it works and is not metered. Low Data Mode alone
    /// does not stop people pictures; mobile data stops them.
    var suitsLongRuns: Bool { network.satisfied && !network.expensive }

    /// The immediate connection state for playback and other work that cannot wait.
    var immediateOffline: OfflineState {
        OfflineState(
            dataMode: network.dataMode, trouble: ServerTrouble.worst([trouble, playbackTrouble]),
            staysOffline: staysOffline)
    }

    /// Time spent suspended cannot prove that a new outage continued without a break.
    func enterBackground() {
        isInBackground = true
        cancelPendingOffline()
    }

    func enterForeground() {
        guard isInBackground else { return }
        isInBackground = false
        updatePresentation()
    }

    private func cancelPendingOffline() {
        pendingOffline?.task.cancel()
        pendingOffline = nil
    }

    private func updatePresentation() {
        let state = immediateOffline
        if state == .online || state == .offline(.chosen) {
            cancelPendingOffline()
            if displayedOffline != state { displayedOffline = state }
            return
        }
        // Ending a choice must not keep showing that choice while the network is checked.
        if displayedOffline == .offline(.chosen) { displayedOffline = .online }
        guard !isInBackground, state != displayedOffline else {
            cancelPendingOffline()
            return
        }
        guard pendingOffline?.state != state else { return }
        cancelPendingOffline()
        let sleep = sleep
        let task = Task { [weak self] in
            do { try await sleep(.seconds(5)) } catch { return }
            guard !Task.isCancelled, let self, self.immediateOffline == state else { return }
            pendingOffline = nil
            displayedOffline = state
        }
        pendingOffline = (state, task)
    }

    // MARK: Reports

    func networkChanged(to network: Network, pathChanged: Bool = true) {
        let old = dataMode
        let hadNetwork = self.network.satisfied
        self.network = network
        // A request without a path cannot tell us whether the server will answer on the new path.
        if !hadNetwork, network.satisfied, troubleWithoutPath {
            trouble = nil
            troubleWithoutPath = false
        }
        dataModeChanged(from: old)
        updatePresentation()
        if pathChanged { onPath?() }
    }

    private func dataModeChanged(from old: DataMode) {
        // A failure without a network says nothing about the server after the network returns.
        if old == .offline, dataMode != .offline { playbackTrouble = nil }
        onDataMode?(old)
    }

    /// The result of a request: its error, or nil for an answer.
    func report(_ error: (any Error)? = nil) {
        var result: ServerTrouble?
        if let error {
            guard let meaning = ServerTrouble(error) else { return }
            result = meaning
        }
        let wasUnreachable = ServerTrouble.worst([trouble, playbackTrouble]) == .unreachable
        trouble = result
        troubleWithoutPath = result == .unreachable && !network.satisfied
        guard result != .unreachable else {
            updatePresentation()
            return
        }
        // A server answer ends the unreachable playback cause, even before another track starts.
        if playbackTrouble == .unreachable { playbackTrouble = nil }
        updatePresentation()
        if wasUnreachable { onAnswer?() }
    }

    /// Playback failed for want of the server, or sounds again.
    func reportPlayback(_ trouble: ServerTrouble?) {
        playbackTrouble = trouble
        updatePresentation()
    }
}

/// Follows the network path and Low Power Mode. It sees constrained Wi-Fi and an expensive path, such as a personal
/// hotspot, too.
private final class NetworkMonitor: @unchecked Sendable {
    typealias Change = @MainActor @Sendable (_ network: ServerConnection.Network, _ pathChanged: Bool) -> Void

    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var last = ServerConnection.Network()
    private var observer: (any NSObjectProtocol)?

    init(onChange: @escaping Change) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let network = lock.withLock {
                last = ServerConnection.Network(
                    satisfied: path.status == .satisfied, constrained: path.isConstrained,
                    cellular: path.usesInterfaceType(.cellular), expensive: path.isExpensive,
                    lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
                return last
            }
            Task { @MainActor in onChange(network, true) }
        }
        observer = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            let network = lock.withLock {
                last.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                return last
            }
            Task { @MainActor in onChange(network, false) }
        }
        monitor.start(queue: DispatchQueue(label: "de.whnr.klassik.connection"))
    }

    deinit {
        monitor.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
