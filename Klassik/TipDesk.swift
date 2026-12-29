import Foundation
import Observation
import SwiftUI
import os

/// The controls that a tip can stand at. `Tips.json` names them.
enum TipControl: String, CaseIterable, Codable, Sendable {
    case timeline
    /// The fermata beside a name.
    case favourite
    /// The first recording of a work.
    case recording
    /// "Add a note here" in the player.
    case addNote
    /// The line of a composer in the Chronology.
    case composerLine
    case libraryEdit
    case searchFilters
    case back

    /// The edge of a control in a page at which its tip stands. Nil while the tip has no room there.
    func edge(of frame: CGRect, on stage: TipStage) -> Edge? {
        let above = frame.minY - stage.area.minY
        let below = stage.area.maxY - frame.maxY
        // At the largest text sizes no side holds the whole tip. A third of the screen is enough, and the text scrolls.
        let room = min(stage.room, stage.area.height / 3)
        switch self {
        case .addNote, .back:
            // The controls above these anchors must stay clear.
            return below >= room ? .bottom : nil
        case .composerLine:
            if above >= room { return .top }
            if below >= room { return .bottom }
            let left = frame.minX - stage.area.minX
            let right = stage.area.maxX - frame.maxX
            let side: Edge = right >= left ? .trailing : .leading
            if stage.width(beside: frame, edge: side) >= min(room, stage.area.width / 2),
                stage.lineHeight(beside: frame, edge: side) > 0
            {
                return side
            }
            return above >= below ? .top : .bottom
        case .recording:
            return above >= room || above >= below ? .top : .bottom
        case .timeline, .favourite, .libraryEdit, .searchFilters:
            return below >= room || below >= above ? .bottom : .top
        }
    }
}

/// One entry of `Tips.json`. The title and the text are keys of the string catalog.
struct ControlTip: Codable, Equatable, Identifiable, Sendable {
    /// Klassik remembers a shown tip by its ID, so an ID never changes.
    let id: String
    let control: TipControl
    /// The lowest order goes first when several controls wait.
    let order: Int
    /// The mark of the subject. A bubble draws none, because its arrow points at the control.
    let symbol: String
    let title: String
    let text: String

    static func read(_ data: Data) throws -> [ControlTip] {
        try JSONDecoder().decode([ControlTip].self, from: data)
    }

    /// The tips of the app. `TipDeskTests` reads the same file, so a broken one never ships.
    static let bundled = load(from: Bundle.main.url(forResource: "Tips", withExtension: "json"))

    static func load(from file: URL?) -> [ControlTip] {
        let log = Logger(subsystem: "de.whnr.klassik", category: "tips")
        guard let file else {
            log.error("Missing Tips.json")
            return []
        }
        do {
            return try read(Data(contentsOf: file))
        } catch {
            log.error("Cannot read Tips.json: \(error.localizedDescription)")
            return []
        }
    }
}

/// The part of the screen between the status bar and the tab row, and the height that a tip needs beside its control.
struct TipStage: Equatable {
    /// A tip of two or three lines with its arrow and the space that `height` keeps, at the default text size.
    static let standardRoom: CGFloat = 132

    var area: CGRect
    var room: CGFloat

    /// The arrow and the space between the bubble and the bottom controls need room too.
    func height(beside frame: CGRect, edge: Edge) -> CGFloat {
        let height: CGFloat
        switch edge {
        case .top: height = frame.minY - area.minY
        case .bottom: height = area.maxY - frame.maxY
        case .leading, .trailing: height = area.height
        }
        return max(0, height - Space.l.points - Space.s.points)
    }

    /// The width available beside a vertical line, including room for the system arrow.
    func width(beside frame: CGRect, edge: Edge) -> CGFloat {
        switch edge {
        case .leading: max(0, frame.minX - area.minX - Space.l.points - Space.s.points)
        case .trailing: max(0, area.maxX - frame.maxX - Space.l.points - Space.s.points)
        case .top, .bottom: .infinity
        }
    }

    /// A side popover centres on the line. Keep it below the heading and above the tab bar.
    func lineHeight(beside frame: CGRect, edge: Edge) -> CGFloat {
        switch edge {
        case .leading, .trailing:
            max(0, 2 * min(frame.midY - area.minY, area.maxY - frame.midY) - Space.l.points - Space.s.points)
        case .top, .bottom:
            height(beside: frame, edge: edge)
        }
    }
}

/// Where an offered control stands.
enum TipPosition: Equatable {
    /// In a bar, or on the screen edge: always in full view. The tip stands at this edge of it.
    case bar(Edge, frame: CGRect? = nil)
    /// In a page that can scroll: its frame on the screen.
    case page(CGRect, aboveLimit: CGFloat? = nil)
}

/// Decides which tip shows. A control offers itself while it is on the front page. The desk opens the first tip that
/// has not shown on this device, once the page rests, and never two at a time.
@MainActor @Observable
final class TipDesk {
    struct Open: Equatable {
        let tip: ControlTip
        let anchor: UUID
        let edge: Edge
        var height: CGFloat = .infinity
        var width: CGFloat = .infinity
        var backFrame: CGRect?

        /// The arrow lies on the edge of the bubble that faces the control.
        var arrowEdge: Edge {
            switch edge {
            case .top: .bottom
            case .bottom: .top
            case .leading: .trailing
            case .trailing: .leading
            }
        }
    }

    private struct Offer: Equatable {
        var control: TipControl
        var position: TipPosition
        /// True after another tip took the turn of this opening.
        var waits = false
    }

    private(set) var open: Open?
    /// The IDs of the tips that have shown on this device.
    private var shown: Set<String>

    private struct BackOffer: Equatable {
        let anchor: UUID
        let control: TipControl?
        let frame: CGRect?
        var waits = false
    }

    private var repeatsBack = false
    private var backOffer: BackOffer?

    /// Onboarding shows no tip. A new desk waits until the app says that Onboarding is over.
    var isOnboarding = true {
        didSet { look() }
    }
    @ObservationIgnored var stage = TipStage(area: .zero, room: 0) {
        didSet { look() }
    }
    /// True while a sheet is open or a playback control is in use.
    @ObservationIgnored var isHeld: @MainActor () -> Bool = { false }
    @ObservationIgnored var isOtherPresentationUp: @MainActor () -> Bool = { false }
    @ObservationIgnored private var offers: [UUID: Offer] = [:]
    @ObservationIgnored private var timer: Task<Void, Never>?
    private let tips: [ControlTip]
    private let defaults: UserDefaults
    private let rest: Duration

    /// `rest` is how long the controls must stand still before a tip opens. It is longer than the slide of a page.
    init(tips: [ControlTip], defaults: UserDefaults, rest: Duration = .milliseconds(700)) {
        self.tips = tips
        self.defaults = defaults
        self.rest = rest
        shown = Set(defaults.stringArray(forKey: Setting.shownTips.rawValue) ?? [])
        if defaults.bool(forKey: Setting.backTipShown.rawValue) { shown.insert("back") }
    }

    /// `-hideTips` switches the tips off, so that a tip never stops a UI walk. `-resetServer` forgets the shown tips.
    static func forLaunch(
        arguments: [String] = ProcessInfo.processInfo.arguments, defaults: UserDefaults = .standard
    ) -> TipDesk {
        let resets = LaunchArgument.resetServer.isSet(in: arguments)
        if resets {
            defaults.removeObject(forKey: Setting.shownTips.rawValue)
            defaults.removeObject(forKey: Setting.backTipShown.rawValue)
        }
        let hidesTips = LaunchArgument.hideTips.isSet(in: arguments)
        let showsTips = LaunchArgument.showTips.isSet(in: arguments)
        let showsBack = showsTips || LaunchArgument.tipRules.isSet(in: arguments)
        let tips = ControlTip.bundled.filter { !hidesTips || (showsBack && $0.control == .back) }
        let desk = TipDesk(tips: tips, defaults: defaults)
        desk.repeatsBack = resets && showsTips
        return desk
    }

    // MARK: Controls

    /// A control is on the front page. It calls again when it moves.
    func offer(_ control: TipControl, from anchor: UUID, at position: TipPosition) {
        let offer = Offer(control: control, position: position, waits: offers[anchor]?.waits ?? false)
        guard offers[anchor] != offer else { return }
        offers[anchor] = offer
        look()
    }

    /// The control has left the front page, and its tip goes with it. Its next offer is a new opening.
    func withdraw(_ anchor: UUID) {
        guard offers.removeValue(forKey: anchor) != nil else { return }
        close(anchor)
    }

    /// The listener has closed the tip.
    func close(_ anchor: UUID) {
        if open?.anchor == anchor { self.open = nil }
        look()
    }

    // MARK: Rules

    /// The tip that a control still has to show.
    func tip(at control: TipControl) -> ControlTip? {
        tips.filter { $0.control == control && !shown.contains($0.id) }.min { $0.order < $1.order }
    }

    var hasShown: Bool { tips.contains { shown.contains($0.id) } }

    /// Back takes the turn only on an opening without another tip.
    func offerBack(from anchor: UUID, beside control: TipControl?, frame: CGRect?) {
        guard repeatsBack || tip(at: .back) != nil || open?.anchor == anchor else { return }
        let waits = backOffer?.anchor == anchor ? backOffer?.waits ?? false : false
        let offer = BackOffer(anchor: anchor, control: control, frame: frame, waits: waits)
        guard backOffer != offer else { return }
        backOffer = offer
        look()
    }

    func withdrawBack(_ anchor: UUID) {
        guard backOffer?.anchor == anchor else { return }
        backOffer = nil
        close(anchor)
    }

    private var nextBack: Open? {
        guard let backOffer, !backOffer.waits,
            backOffer.control.map({ tip(at: $0) == nil }) ?? true,
            !offers.values.contains(where: { $0.waits && $0.control != .timeline }),
            let tip = repeatsBack ? tips.first(where: { $0.control == .back }) : self.tip(at: .back),
            let frame = backOffer.frame, let offer = backPosition(for: backOffer),
            edge(of: offer) != nil
        else { return nil }
        let height = height(of: offer, edge: .bottom)
        guard height > 0 else { return nil }
        return Open(tip: tip, anchor: backOffer.anchor, edge: .bottom, height: height, backFrame: frame)
    }

    private func backPosition(for offer: BackOffer) -> Offer? {
        guard let frame = offer.frame else { return nil }
        return Offer(control: .back, position: .bar(.bottom, frame: frame))
    }

    /// Settings, Show Tips Again.
    func showAgain() {
        shown = []
        backOffer?.waits = false
        defaults.removeObject(forKey: Setting.shownTips.rawValue)
        defaults.removeObject(forKey: Setting.backTipShown.rawValue)
        for anchor in offers.keys { offers[anchor]?.waits = false }
        look()
    }

    /// Opens the first tip in turn. True when something holds that tip back, so that the desk must look again.
    @discardableResult
    func settle() -> Bool {
        guard open == nil, !isOnboarding, let next = self.next ?? nextBack else { return false }
        if isHeld() { return true }
        backOffer?.waits = true
        // The timeline comes with the music, over any page. The tip of that page then waits for the next opening.
        for anchor in offers.keys where next.tip.control == .timeline || anchor == next.anchor {
            offers[anchor]?.waits = true
        }
        shown.insert(next.tip.id)
        defaults.set(shown.sorted(), forKey: Setting.shownTips.rawValue)
        self.open = next
        return false
    }

    private var next: Open? {
        offers.compactMap { anchor, offer -> Open? in
            guard !offer.waits, let tip = self.tip(at: offer.control), let edge = self.edge(of: offer) else {
                return nil
            }
            let height = height(of: offer, edge: edge)
            let width = width(of: offer, edge: edge)
            guard height > 0, width > 0 else { return nil }
            return Open(tip: tip, anchor: anchor, edge: edge, height: height, width: width)
        }
        .min { $0.tip.order < $1.tip.order }
    }

    /// Nil while the control is not in full view.
    private func edge(of offer: Offer) -> Edge? {
        switch offer.position {
        case .bar(let edge, let frame):
            guard frame.map({ !$0.isEmpty && stage.area.contains($0) }) ?? true else { return nil }
            return edge
        case .page(let frame, _):
            guard !frame.isEmpty, stage.area.contains(frame) else { return nil }
            return offer.control.edge(of: frame, on: stage(for: offer))
        }
    }

    private func height(of offer: Offer, edge: Edge) -> CGFloat {
        switch offer.position {
        case .bar(_, let frame):
            return frame.map { stage.height(beside: $0, edge: edge) } ?? stage.area.height
        case .page(let frame, _):
            let stage = stage(for: offer)
            if offer.control == .composerLine { return stage.lineHeight(beside: frame, edge: edge) }
            return stage.height(beside: frame, edge: edge)
        }
    }

    private func width(of offer: Offer, edge: Edge) -> CGFloat {
        guard offer.control == .composerLine, case .page(let frame, _) = offer.position else { return .infinity }
        return stage(for: offer).width(beside: frame, edge: edge)
    }

    private func stage(for offer: Offer) -> TipStage {
        guard case .page(_, let limit) = offer.position, let limit, limit > stage.area.minY else { return stage }
        var stage = stage
        stage.area = CGRect(
            x: stage.area.minX, y: limit, width: stage.area.width, height: max(0, stage.area.maxY - limit))
        return stage
    }

    /// Settles when nothing has changed for the length of `rest`.
    private func look() {
        timer?.cancel()
        if let current = open {
            let back = backOffer.flatMap { $0.anchor == current.anchor ? backPosition(for: $0) : nil }
            if let offer = offers[current.anchor] ?? back, edge(of: offer) != nil, !isOnboarding,
                !isOtherPresentationUp()
            {
                let height = height(of: offer, edge: current.edge)
                let width = width(of: offer, edge: current.edge)
                if height > 0, width > 0 {
                    if current.height != height { open?.height = height }
                    if current.width != width { open?.width = width }
                    if current.tip.control == .back, current.backFrame != backOffer?.frame {
                        open?.backFrame = backOffer?.frame
                    }
                    return
                }
            }
            open = nil
        }
        guard !isOnboarding, next != nil || nextBack != nil else { return }
        timer = Task { [weak self, rest] in
            repeat {
                do { try await Task.sleep(for: rest) } catch { return }
            } while self?.settle() == true
        }
    }
}
