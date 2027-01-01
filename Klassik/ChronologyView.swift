import SwiftUI
import UIKit

/// The Chronology tab: the overview of all composers, or one composer among the contemporaries.
/// It sorts the whole library, so it is a view of its own: a move to another composer must not build it again.
struct ChronologyView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let enrichment = model.enrichment
        let people = model.people
        ChronologyPage(
            latest: Chronology(
                index: model.library.index, facts: { people.facts(of: .composer($0)) },
                year: { enrichment.composed($0)?.span.start }))
    }
}

/// The page draws what `Chronology` gives and holds the position.
private struct ChronologyPage: View {
    let latest: Chronology

    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Setting.timelineSide.rawValue) private var side = TimelineSide.standard
    @State private var position = Chronology.Position(level: .overview, composer: nil)
    @State private var facts = ChronologyFacts()
    @State private var listed: ListedWorks?
    @State private var tipLine = ChronologyTipLine()
    /// The footnote line of a row of works, scaled with Dynamic Type.
    @ScaledMetric(relativeTo: .footnote) private var rowLine = TypeStyle.footnote.size * TypeStyle.footnote.lineHeight

    private var chronology: Chronology { facts.shown(latest) }

    var body: some View {
        let chronology = self.chronology
        let focus = position.level == .composer ? chronology.composer(named: position.composer) : nil
        let playing = model.playingWork
        let order = model.recordingOrder
        let lines = chronology.lines(playing: playing) { order.isFavourite($0) }
        let left = side == .left ? Layout.chartTimelineGap : 0
        let gaps = (left: left, right: Layout.chartTimelineGap - left)
        let insets = Layout.sideInsets(timelineOnLeft: model.showsTimeline ? side == .left : nil)
        VStack(alignment: .leading, spacing: 0) {
            ChronologyHead(chronology: chronology, focus: focus)
                .padding(.top, Layout.chronologyHeadTop)
                .padding(.leading, insets.left)
                .padding(.trailing, insets.right)
                .frame(minHeight: Layout.chronologyHeadHeight, alignment: .topLeading)
                // Only the chart and the works move. The head names the next composer at once.
                .transaction { $0.animation = nil }
            // The chart takes the room below the line and grows when the line goes.
            StatusLine(top: Layout.statusChronologyTop, showsOffline: waitsOffline)
                .padding(.leading, insets.left)
                .padding(.trailing, insets.right)
            GeometryReader { proxy in
                let rowHeight = rowLine + Chronology.Chart.rowPadding
                ChronologyChart(
                    chronology: chronology, focus: focus, playing: playing, lines: lines,
                    lastOpened: model.chronology.lastOpened, size: proxy.size, rowHeight: rowHeight, gaps: gaps,
                    tipLine: tipLine, rests: { facts.chart(rests: $0, latest: latest) }, move: move, list: list
                )
                // The works stand at their final place at once, so lines and dots must not glide to a new height.
                .transaction(value: proxy.size) { $0.animation = nil }
                // Lane offsets belong to one ordered set of composers.
                .id(chronology.composers.map(\.name))
                .transition(.identity)
            }
            // The chart is a new view when a lookup adds a composer. The tip stays with the page and keeps its turn.
            .modifier(ComposerLineTip(line: tipLine, isOffered: !chronology.composers.isEmpty))
            .overlay {
                if chronology.composers.isEmpty {
                    ContentUnavailableView(
                        "No Composers", systemImage: "calendar",
                        description: Text("Composers appear here when Wikidata gives their life dates."))
                }
            }
            .padding(.top, Layout.headBottom)
            .padding(.bottom, Layout.headBottom)
            .padding(.leading, gaps.left)
            .padding(.trailing, gaps.right)
        }
        .motion(
            .glide,
            value: model.statusLine != nil && (waitsOffline || model.statusLine != .offline(model.displayedOffline))
        )
        .background(Palette.backgroundPage)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(focus == nil ? "Composer" : "All") {
                    let shown = chronology.composer(named: position.composer) ?? chronology.composers.first
                    let level = focus == nil ? Chronology.Level.composer : .overview
                    withAnimation(Motion.glide.animation(reduceMotion: reduceMotion)) {
                        move(to: Chronology.Position(level: level, composer: shown?.name))
                    }
                }
                .disabled(chronology.composers.isEmpty)
                .accessibilityIdentifier("chronology-level")
            }
        }
        .pageTitle(L("Chronology"))
        .sheet(item: $listed) { listed in
            ListedWorksSheet(listed: listed) { work in
                self.listed = nil
                navigator.open(.work(work.id), in: .chronology)
            }
        }
        .onChange(of: navigator.selection, initial: true) { _, tab in
            guard tab == .chronology else { return }
            position = model.chronology.open(chronology, playing: model.playingWork)
        }
        .onAppear {
            // A Back swipe can show the page before the tab changes. It must not change when the finger lifts.
            guard navigator.selection != .chronology else { return }
            position = model.chronology.open(chronology, playing: model.playingWork)
        }
        .onChange(of: navigator.chronologyReturns) {
            let next = model.chronology.returnToCurrent(chronology, playing: model.playingWork)
            withAnimation(Motion.glide.animation(reduceMotion: reduceMotion)) { position = next }
        }
        .onChange(of: chronology.composers.map(\.name)) {
            if navigator.selection == .chronology {
                position = model.chronology.open(chronology, playing: model.playingWork)
                return
            }
            // A sync or a lookup can take the composer off the chart.
            if position.level == .composer, chronology.composer(named: position.composer) == nil {
                position = chronology.opening(playing: nil, left: position)
            }
        }
    }

    /// The offline line says why the first lookups wait. Later the Chronology shows only what is on the device, so it
    /// needs no line.
    private var waitsOffline: Bool {
        model.displayedOffline.isOffline && model.lookups.isUnfinished && !model.library.classical.isEmpty
    }

    /// The caller sets the motion, so that all that changes with the position runs in the same one.
    private func move(to next: Chronology.Position) {
        position = next
        model.chronology.keep(next)
    }

    private func list(_ row: Chronology.Row) {
        listed = ListedWorks(title: "\(row.years), \(row.title)", works: row.works)
    }
}

/// The name of the composer in focus, which opens the composer page, and the facts line. The name is
/// a page title: `h1[class]` in specimen.css sets it over the `t-title2` class.
private struct ChronologyHead: View {
    let chronology: Chronology
    let focus: Chronology.Composer?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let focus {
                NavigationLink(value: Page.composer(focus.name)) {
                    Text(focus.name)
                        .typeStyle(Layout.pageTitle)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chronology-name")
            } else {
                Text("All composers")
                    .typeStyle(Layout.pageTitle)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            // The head keeps the height of its fullest line, so that no composer moves the top of the chart.
            ZStack(alignment: .topLeading) {
                Text(fullest.map { facts(of: $0) } ?? "")
                    .hidden()
                    .accessibilityHidden(true)
                Text(line)
            }
            .typeStyle(Layout.chronologyLine)
            .foregroundStyle(Palette.textSecondary)
        }
    }

    private var fullest: Chronology.Composer? {
        chronology.composers.max {
            ($0.activeFrom == nil ? 0 : 1, $0.works.count) < ($1.activeFrom == nil ? 0 : 1, $1.works.count)
        }
    }

    private var line: String {
        guard let focus else {
            guard let years = chronology.overviewYears else { return "" }
            let count = WorkIndex.Recording.count(chronology.composers.count, .composer)
            return "\(count), \(years.lowerBound + 10)–\(years.upperBound - 5)"
        }
        return facts(of: focus)
    }

    private func facts(of composer: Chronology.Composer) -> String {
        let life = Chronology.life(born: composer.born, died: composer.died)
        let active = composer.activeFrom.map { L("active from \(String($0))") }
        return [life, WorkIndex.Recording.count(composer.works.count, .work), active].compactMap(\.self)
            .joined(separator: ", ")
    }
}

/// The works behind one row that stands for several.
struct ListedWorks: Identifiable {
    var title: String
    var works: [WorkIndex.Work]
    var id: String { title }
}

private struct ListedWorksSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let listed: ListedWorks
    let open: (WorkIndex.Work) -> Void

    var body: some View {
        NavigationStack {
            // This drawer holds works, so it follows the plain page list at every detent.
            PageList {
                ForEach(listed.works) { work in
                    Button {
                        open(work)
                    } label: {
                        DisclosureRow {
                            VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                                MarkedTitle(title: work.title, isFavourite: model.recordingOrder.isFavourite(work))
                                    .ink()
                                Text(WorkRow.detail(of: work, composed: model.enrichment.composed(work)?.span.text))
                                    .typeStyle(.footnote)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .workActions(work, order: model.recordingOrder)
                    .itemSeparator(first: work.id == listed.works.first?.id, last: work.id == listed.works.last?.id)
                    .accessibilityIdentifier("chronology-listed-work")
                }
            }
            .environment(\.pageHeading, "")
            // The specimen sheet head replaces the bar: a leading title and a plain Done.
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                SheetHead(title: listed.title, done: { dismiss() })
                    .background(Palette.backgroundElevated)
            }
        }
        .systemSheet([.medium, .large])
    }
}

/// The chart: the picture, the column of works over it, and the gestures. The rows stay at the places of `Chronology`:
/// only the picture moves.
private struct ChronologyChart: View {
    typealias Chart = Chronology.Chart

    let chronology: Chronology
    let focus: Chronology.Composer?
    let playing: WorkIndex.Work?
    let lines: [ChronologyLine]
    let lastOpened: String?
    let size: CGSize
    let rowHeight: CGFloat
    /// The room beside the chart up to the edges of the screen.
    let gaps: (left: CGFloat, right: CGFloat)
    let tipLine: ChronologyTipLine
    /// Says when the chart comes to rest and when it leaves it.
    let rests: (Bool) -> Void
    let move: (Chronology.Position) -> Void
    let list: (Chronology.Row) -> Void

    @Environment(AppNavigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var scrub = ChronologyScrub()
    /// The height of a scrubbing finger. Only the label reads it, so a drag along one line draws nothing else again.
    @State private var finger: CGFloat = 0
    @State private var shown = ShownPose()
    /// True while a scrubbing finger is down. It turns false on a cancel too, which ends the touch without `onEnded`.
    @GestureState private var isScrubbing = false
    @ScaledMetric(relativeTo: .caption2) private var yearSize = Layout.chronologyYear.size

    private var yearWidth: CGFloat {
        let font = UIFont.monospacedDigitSystemFont(ofSize: yearSize, weight: .regular)
        let measured = ("0000" as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
        return max(Layout.tickWidth, measured)
    }

    var body: some View {
        let camera = chronology.camera(on: focus, size: size, rowHeight: rowHeight, yearWidth: yearWidth)
        let rest = chronology.pose(at: camera, focus: focus, lastOpened: lastOpened, picked: nil)
        let pose = scrub.held?.picking(scrub.lane) ?? rest
        let columns = workColumns(from: shown.pose, to: rest)
        let restingLine = scrub.isRunning ? nil : chronology.tipLine(in: rest, focus: focus)
        ChronologyFrame(pose: pose, shown: shown) { frame in
            ZStack(alignment: .topLeading) {
                ChronologyPicture(
                    lines: lines, years: chronology.overviewYears ?? 0...1, pose: frame,
                    rowHeight: rowHeight, yearSize: yearSize, yearWidth: yearWidth)
                if let lane = frame.workLane, let rows = columns[lane] {
                    works(rows)
                        .opacity(frame.workOpacity)
                        .id(chronology.composers[lane].name)
                        .transition(.identity)
                }
                elements(at: frame)
            }
            .transaction { $0.animation = nil }
            // Only a frame at rest has its lines where the tip expects them.
            .onChange(of: frame == rest ? restingLine : nil, initial: true) { _, line in tipLine.frame = line }
            .onChange(of: frame == rest && !scrub.isRunning, initial: true) { _, isAtRest in rests(isAtRest) }
        }
        .id(scrub.catches)
        // Each place cross-fades as a whole when Reduce Motion is on.
        .id(reduceMotion ? focus?.name : nil)
        .transition(.opacity)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .overlay(alignment: .topLeading) { label(at: pose.camera) }
        .contentShape(.rect)
        .onTapGesture(coordinateSpace: .local) { point in
            tap(at: point, pose: reduceMotion ? rest : shown.pose ?? rest)
        }
        .simultaneousGesture(scrubGesture(rest: rest))
        .onChange(of: isScrubbing) { _, scrubbing in
            if !scrubbing { cancel() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { cancel() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chronology-chart")
    }

    /// Only the displayed column and the destination can appear during the fade. Lay them out once per change.
    private func workColumns(from shown: ChronologyPose?, to rest: ChronologyPose) -> [Int: [Chronology.Row]] {
        let lanes = Set([shown?.workLane, rest.workLane].compactMap { $0 })
        return Dictionary(
            uniqueKeysWithValues: lanes.filter { chronology.composers.indices.contains($0) }.map { lane in
                let composer = chronology.composers[lane]
                let scale = chronology.scale(of: composer, height: size.height, rowHeight: rowHeight)
                return (lane, chronology.rows(of: composer, scale: scale))
            })
    }

    private func works(_ rows: [Chronology.Row]) -> some View {
        let left = Chart.rowsX(width: size.width, yearWidth: yearWidth)
        return ZStack(alignment: .topLeading) {
            ForEach(rows) { row in
                ChronologyRow(row: row, marked: row.works.contains { $0.id == playing?.id }) { open(row) }
                    .frame(width: max(0, size.width - left), height: rowHeight, alignment: .leading)
                    .position(x: left + (size.width - left) / 2, y: row.y)
            }
        }
    }

    /// The lines on the screen as buttons for VoiceOver. The picture is one drawing and has no parts.
    private func elements(at pose: ChronologyPose) -> some View {
        let rest = pose.camera
        return ForEach(chronology.lanes(in: rest), id: \.self) { lane in
            let composer = chronology.composers[lane]
            if pose.overview >= 0.5 || lane != pose.focusLane {
                let top = max(0, rest.y(composer.born))
                let bottom = min(size.height, rest.y(composer.end(now: chronology.now)))
                Color.clear
                    .contentShape(.rect)
                    .frame(width: Layout.line, height: max(Layout.line, bottom - top))
                    .accessibilityElement()
                    .accessibilityLabel(composer.name)
                    .accessibilityValue(Chronology.life(born: composer.born, died: composer.died))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { glide { show(composer) } }
                    .accessibilityIdentifier("chronology-line")
                    .position(x: rest.x(lane), y: (top + bottom) / 2)
            }
        }
        .transaction { $0.animation = nil }
    }

    private func label(at camera: ChronologyCamera) -> some View {
        ZStack(alignment: .topLeading) {
            if let lane = scrub.lane, chronology.composers.indices.contains(lane) {
                ChronologyPickLabel(
                    name: chronology.composers[lane].name, x: camera.x(lane),
                    left: Space.xs.points - gaps.left, right: size.width + gaps.right - Space.xs.points,
                    finger: $finger)
            }
        }
        .motion(.inPlace, value: scrub.lane == nil)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Gestures

    private func glide(_ changes: () -> Void) {
        withAnimation(Motion.glide.animation(reduceMotion: reduceMotion), changes)
    }

    private func show(_ composer: Chronology.Composer) {
        move(Chronology.Position(level: .composer, composer: composer.name))
    }

    /// A chart that the finger held goes on to its place.
    private func cancel() {
        guard scrub.isRunning else { return }
        glide { scrub.cancel() }
    }

    /// A row of one work opens its work page; a row of several lists them.
    private func open(_ row: Chronology.Row) {
        guard scrub.tapIsLive() else { return }
        if !row.opensList {
            navigator.open(.work(row.works[0].id), in: .chronology)
        } else {
            list(row)
        }
    }

    /// A tap picks a work of the focus composer on its dot or beside the focus line. In the overview it opens the
    /// nearest line. The rows are buttons of their own.
    private func tap(at point: CGPoint, pose: ChronologyPose) {
        guard scrub.tapIsLive() else { return }
        if pose.overview >= 0.5 {
            let distance = { (lane: Int) in abs(pose.camera.x(lane) - point.x) }
            guard let near = chronology.lanes(in: pose.camera).min(by: { distance($0) < distance($1) }) else { return }
            glide { show(chronology.composers[near]) }
        } else if let work = chronology.work(at: point, in: pose) {
            navigator.open(.work(work.id), in: .chronology)
        }
    }

    /// A sideways drag scrubs across the lines on the screen. The chart stands still until the finger lifts. Then it
    /// glides to the picked composer.
    private func scrubGesture(rest: ChronologyPose) -> some Gesture {
        DragGesture(minimumDistance: Chart.scrubStart, coordinateSpace: .local)
            .updating($isScrubbing) { _, state, _ in state = true }
            .onChanged { drag in
                if !scrub.isRunning {
                    // A drag from the leading screen edge is the system back swipe, not a scrub.
                    guard drag.startLocation.x >= Layout.edge,
                        abs(drag.translation.width) > abs(drag.translation.height)
                    else { return }
                    let frame = reduceMotion ? rest : shown.pose ?? rest
                    let reach = chronology.reach(
                        from: drag.startLocation.x, inOverview: frame.overview >= 0.5, camera: frame.camera)
                    scrub.begin(reach, names: chronology.composers.map(\.name), at: frame, moving: frame != rest)
                }
                finger = drag.location.y
                scrub.drag(by: drag.translation.width)
            }
            .onEnded { _ in
                glide {
                    guard let name = scrub.lift(names: chronology.composers.map(\.name)) else { return }
                    move(Chronology.Position(level: .composer, composer: name))
                }
            }
    }
}

/// The name of the picked composer. It stands over the picked line, which need not be under the finger, and above the
/// finger. It keeps clear of the edges of the screen.
private struct ChronologyPickLabel: View {
    let name: String
    let x: CGFloat
    let left: CGFloat
    let right: CGFloat
    @Binding var finger: CGFloat

    var body: some View {
        let bottom = finger - Layout.pickLabelAbove
        ViewThatFits(in: .horizontal) {
            text.fixedSize()
            text.fixedSize(horizontal: false, vertical: true)
        }
        .visualEffect { [x, left, right] content, label in
            let place = min(max(x - label.size.width / 2, left), right - label.size.width)
            return content.offset(x: place, y: bottom - label.size.height)
        }
        .frame(maxWidth: right - left, alignment: .leading)
    }

    private var text: some View {
        Text(name)
            .typeStyle(Layout.workRow)
            .foregroundStyle(Palette.textPrimary)
            .padding(.vertical, Layout.pickLabelVertical)
            .padding(.horizontal, Layout.pickLabelHorizontal)
            .background(Palette.backgroundElevated, in: .rect(cornerRadius: Layout.pickLabelCorner))
            .shadow(
                color: .black.opacity(Layout.pickLabelShadowOpacity), radius: Layout.pickLabelShadow / 2,
                y: Layout.pickLabelShadowY
            )
    }
}

/// The drawing, the rows and their accessibility elements use the same presentation value.
private struct ChronologyFrame<Content: View>: View, Animatable {
    var pose: ChronologyPose
    let shown: ShownPose
    let content: (ChronologyPose) -> Content

    nonisolated var animatableData: ChronologyPose {
        get { pose }
        set { pose = newValue }
    }

    var body: some View {
        shown.pose = pose
        return content(pose)
    }
}

/// A row in the column of works: the year or span, then the title or the count. The playing work takes the tint.
private struct ChronologyRow: View {
    @Environment(AppModel.self) private var model
    let row: Chronology.Row
    let marked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: Layout.workRowGap) {
                Text(row.years)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize()
                MarkedTitle(
                    title: row.title,
                    isFavourite: !row.opensList && model.recordingOrder.isFavourite(row.works[0])
                )
                .foregroundStyle(marked ? Palette.tint : Palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            }
            .typeStyle(Layout.workRow)
            .padding(.horizontal, Layout.workRowPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect(cornerRadius: Layout.workRowCorner))
        }
        .buttonStyle(ChronologyRowPress())
        // A sideways swipe over the chart scrubs, so the row takes only the long-press menu.
        .workActions(row.opensList ? nil : row.works.first, order: model.recordingOrder, swipes: false)
        .accessibilityLabel("\(row.years), \(row.title)")
        .accessibilityAddTraits(marked ? .isSelected : [])
        .accessibilityIdentifier(row.opensList ? "chronology-works" : "chronology-work")
    }
}

/// The pressed row takes the quiet fill, as `.wrow:active` in the specimen.
private struct ChronologyRowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                configuration.isPressed ? Palette.fillQuiet.color : .clear,
                in: .rect(cornerRadius: Layout.workRowCorner))
    }
}
