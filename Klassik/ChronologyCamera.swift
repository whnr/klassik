import SwiftUI

/// Which part of the Chronology picture the chart shows. The picture has one lane for each composer and one height for
/// each year, and both stay. So a motion moves only the camera, and axis, lines and dots agree in every frame.
///
/// Each place is a start and a number of equal steps, across and down alike. A spring that moves these numbers then
/// moves every mark along one straight line, and the slide and the zoom end together. The number of years on the
/// screen would not do: it divides, so the zoom would stay behind the slide and catch up at the end.
struct ChronologyCamera: Equatable, Sendable {
    /// The place of the first lane, and the way from one lane to the next.
    var firstLane: CGFloat
    var pitch: CGFloat
    /// The edges of the lanes.
    var left: CGFloat
    var right: CGFloat
    /// The place of the year 0, far above the chart, and the way from one year to the next.
    var yearZero: CGFloat
    var yearPitch: CGFloat
    var height: CGFloat

    /// The place of a composer in focus.
    var middle: CGFloat { (left + right) / 2 }

    func x(_ lane: Int) -> CGFloat { firstLane + CGFloat(lane) * pitch }

    func y(_ year: Int) -> CGFloat { yearZero + CGFloat(year) * yearPitch }
}

/// What a sideways drag can pick: the lines on the screen, the one where it begins, and the way for each.
struct ChronologyReach: Equatable, Sendable {
    /// The lanes of the lines on the screen, from left to right.
    var lanes: [Int]
    /// The index in `lanes` of the line where the drag begins.
    var start: Int
    var way: CGFloat

    /// The lane that a finger picks after its way from where it went down. Past the last line it stays there.
    func lane(after travel: CGFloat) -> Int? {
        guard !lanes.isEmpty else { return nil }
        // A chart without width has no way between its lines.
        guard way > 0 else { return lanes[start] }
        let most = CGFloat(lanes.count)
        // `Int` cuts towards zero, so the finger needs the same way to the left and to the right.
        let passed = Int(min(max(travel / way, -most), most))
        return lanes[min(max(start + passed, 0), lanes.count - 1)]
    }
}

/// The camera and the ink of every composer as one row of numbers, which SwiftUI moves on one spring.
struct ChronologyPose: VectorArithmetic, Sendable {
    /// How a composer is drawn, each from 0 to 1.
    struct Weights: Equatable, Sendable {
        /// In focus, or in the overview the composer last opened.
        var focus: CGFloat
        /// Under the finger of a scrub.
        var picked: CGFloat
        /// Not active in the years of the focus composer.
        var dim: CGFloat
    }

    private var numbers: [Double]
    /// The numbers before the inks: the camera and the overview.
    private static let head = 8

    private init(numbers: [Double]) { self.numbers = numbers }

    init(camera: ChronologyCamera, overview: Bool, inks: [Weights], workLane: Int? = nil) {
        let head: [CGFloat] = [
            camera.firstLane, camera.pitch, camera.left, camera.right, camera.yearZero, camera.yearPitch,
            camera.height, overview ? 1 : 0,
        ]
        numbers =
            (head
            + inks.enumerated().flatMap { lane, ink in
                [ink.focus, ink.picked, ink.dim, lane == workLane ? 1 : 0]
            }).map { Double($0) }
    }

    var camera: ChronologyCamera {
        ChronologyCamera(
            firstLane: numbers[0], pitch: numbers[1], left: numbers[2], right: numbers[3], yearZero: numbers[4],
            yearPitch: numbers[5], height: numbers[6])
    }

    /// 1 in the overview, 0 with one composer in focus.
    var overview: CGFloat { numbers[7] }

    func ink(of lane: Int) -> Weights {
        let at = Self.head + lane * 4
        return Weights(focus: numbers[at], picked: numbers[at + 1], dim: numbers[at + 2])
    }

    private var lanes: Range<Int> { 0..<max(0, (numbers.count - Self.head) / 4) }

    /// Picking changes only the highlight. The camera, all other ink and the work fade stay where they are.
    func picking(_ picked: Int?) -> Self {
        guard let picked, lanes.contains(picked) else { return self }
        var result = self
        result.numbers[Self.head + picked * 4 + 1] = 1
        return result
    }

    /// A column fades out in the first half of a move and in during the second.
    var workLane: Int? { lanes.first { numbers[Self.head + $0 * 4 + 3] > 0.5 } }

    var workOpacity: CGFloat {
        guard let workLane else { return 0 }
        return min(1, 2 * numbers[Self.head + workLane * 4 + 3] - 1)
    }

    var focusLane: Int? {
        lanes.filter { ink(of: $0).focus > 0 }.max { ink(of: $0).focus < ink(of: $1).focus }
    }

    static let zero = ChronologyPose(numbers: [])

    static func + (a: ChronologyPose, b: ChronologyPose) -> ChronologyPose { join(a, b, +) }
    static func - (a: ChronologyPose, b: ChronologyPose) -> ChronologyPose { join(a, b, -) }

    private static func join(
        _ a: ChronologyPose, _ b: ChronologyPose, _ sum: (Double, Double) -> Double
    ) -> ChronologyPose {
        let count = max(a.numbers.count, b.numbers.count)
        return ChronologyPose(numbers: (0..<count).map { sum(a.number($0), b.number($0)) })
    }

    /// VectorArithmetic also adds and subtracts the empty zero vector.
    private func number(_ index: Int) -> Double { index < numbers.count ? numbers[index] : 0 }

    mutating func scale(by factor: Double) {
        for index in numbers.indices { numbers[index] *= factor }
    }

    var magnitudeSquared: Double { numbers.reduce(0) { $0 + $1 * $1 } }
}

/// The facts that the chart draws. A lane belongs to one ordered set of composers, so new facts wait until the chart
/// stands still. A glide and a scrub keep the lanes of their start.
struct ChronologyFacts {
    private var held: Chronology?

    func shown(_ latest: Chronology) -> Chronology { held ?? latest }

    mutating func chart(rests: Bool, latest: Chronology) {
        if rests {
            held = nil
        } else if held == nil {
            held = latest
        }
    }
}

/// One composer in the picture.
struct ChronologyLine: Equatable, Sendable {
    var segments: [Chronology.Segment]
    /// The years with a work, each once: two dots of one year have the same place.
    var dots: [Int]
    /// The years with a favourite work. Its dot takes the accent and lies on top of its year.
    var favourites: [Int]
    /// The composer of what plays.
    var plays: Bool
    /// The year of the playing work.
    var playingYear: Int?
}

extension Chronology {
    /// Every composer of the picture, in the order of the lanes.
    func lines(playing: WorkIndex.Work?, favourite: (WorkIndex.Work) -> Bool) -> [ChronologyLine] {
        composers.map { composer in
            var line = ChronologyLine(
                segments: segments(of: composer), dots: [], favourites: [], plays: composer.name == playing?.composer)
            // The dated works come by year, so an equal year is the last one.
            for work in composer.works {
                guard let year = work.year else { break }
                if favourite(work.work) {
                    if line.favourites.last != year { line.favourites.append(year) }
                } else if line.dots.last != year {
                    line.dots.append(year)
                }
                if work.id == playing?.id { line.playingYear = year }
            }
            return line
        }
    }

    /// Where the chart rests: on a composer in the middle with their life from top to bottom, or on the overview.
    func camera(
        on focus: Composer?, size: CGSize, rowHeight: CGFloat, yearWidth: CGFloat = Layout.tickWidth
    ) -> ChronologyCamera {
        let gutter = Chart.gutterWidth(for: yearWidth)
        guard let focus else {
            let years = overviewYears ?? 0...1
            let left = gutter + Chart.overviewInset
            let pitch = (size.width - left) / CGFloat(max(1, composers.count))
            let yearPitch = size.height / CGFloat(years.upperBound - years.lowerBound)
            return ChronologyCamera(
                firstLane: left + pitch / 2, pitch: pitch, left: 0, right: size.width,
                yearZero: -CGFloat(years.lowerBound) * yearPitch, yearPitch: yearPitch, height: size.height)
        }
        let scale = scale(of: focus, height: size.height, rowHeight: rowHeight)
        // In a chart lower than two rows the years would run upwards.
        let yearPitch = max(0, scale.y(focus.born + 1) - scale.y(focus.born))
        var camera = ChronologyCamera(
            firstLane: 0, pitch: 0, left: gutter + Chart.laneInset,
            right: Chart.lanesRight(width: size.width, yearWidth: yearWidth),
            yearZero: rowHeight / 2 - CGFloat(focus.born) * yearPitch, yearPitch: yearPitch, height: size.height)
        camera.pitch = (camera.right - camera.left) / CGFloat(2 * Chart.side + 1)
        camera.firstLane = camera.middle - CGFloat(composers.firstIndex(of: focus) ?? 0) * camera.pitch
        return camera
    }

    /// The composers whose line stands on the screen.
    func lanes(in camera: ChronologyCamera) -> [Int] {
        composers.indices.filter { lane in
            let x = camera.x(lane)
            return x >= camera.left && x <= camera.right && camera.y(composers[lane].born) < camera.height
                && camera.y(composers[lane].end(now: now)) > 0
        }
    }

    /// What a drag that goes down at `x` can pick. With one composer in focus it begins in the middle, also on a chart
    /// that it stops on the way. In the overview it begins at the line under the finger.
    func reach(from x: CGFloat, inOverview: Bool, camera: ChronologyCamera) -> ChronologyReach {
        let lanes = lanes(in: camera)
        let start = inOverview ? x : camera.middle
        let nearest = lanes.indices.min { abs(camera.x(lanes[$0]) - start) < abs(camera.x(lanes[$1]) - start) }
        return ChronologyReach(
            lanes: lanes, start: nearest ?? 0, way: inOverview ? camera.pitch * Chart.overviewWay : Chart.laneWay)
    }

    func pose(at camera: ChronologyCamera, focus: Composer?, lastOpened: String?, picked: Int?) -> ChronologyPose {
        let bright = focus.map { Set(contemporaries(of: $0).map(\.name)).union([$0.name]) }
        let marked = focus?.name ?? lastOpened
        return ChronologyPose(
            camera: camera, overview: focus == nil,
            inks: composers.enumerated().map { lane, composer in
                ChronologyPose.Weights(
                    focus: composer.name == marked ? 1 : 0, picked: lane == picked ? 1 : 0,
                    dim: bright?.contains(composer.name) == false ? 1 : 0)
            }, workLane: focus.flatMap { composers.firstIndex(of: $0) }
        )
    }

    /// A tap beside a displayed focus line uses that line's actual position and the displayed year scale.
    func work(at point: CGPoint, in pose: ChronologyPose) -> Work? {
        let camera = pose.camera
        guard let lane = pose.focusLane, lanes(in: camera).contains(lane),
            abs(point.x - camera.x(lane)) < Chart.focusReach
        else { return nil }
        let composer = composers[lane]
        let distance = { (work: Work) in abs(camera.y(work.year ?? composer.born) - point.y) }
        guard let near = composer.dated.min(by: { distance($0) < distance($1) }),
            distance(near) < Chart.dotReach
        else { return nil }
        return near
    }
}
