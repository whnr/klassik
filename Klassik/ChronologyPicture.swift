import SwiftUI

/// The place of the picture in the frame on the screen. A drag that stops a moving chart starts from it.
@MainActor final class ShownCamera {
    var camera: ChronologyCamera?
}

/// The bands, years, lines and dots of the Chronology. SwiftUI gives it the pose of each frame, and it draws only what
/// stands in the window: with one composer in focus some fifteen lines with their dots.
struct ChronologyPicture: View, Animatable {
    let lines: [ChronologyLine]
    /// The years of the whole picture.
    let years: ClosedRange<Int>
    var pose: ChronologyPose
    let rowHeight: CGFloat
    /// The text size of the years and the period names, scaled with Dynamic Type.
    let yearSize: CGFloat
    let shown: ShownCamera

    nonisolated var animatableData: ChronologyPose {
        get { pose }
        set { pose = newValue }
    }

    var body: some View {
        shown.camera = pose.camera
        return Canvas { context, size in
            drawPeriods(in: context, size: size)
            drawYears(in: context, size: size)
            drawLines(in: context, size: size)
        }
        .accessibilityHidden(true)
    }

    private func drawPeriods(in canvas: GraphicsContext, size: CGSize) {
        guard pose.overview > 0 else { return }
        var context = canvas
        context.opacity = pose.overview
        let camera = pose.camera
        for (index, period) in Chronology.periods.enumerated()
        where period.end >= years.lowerBound && period.start <= years.upperBound {
            let top = camera.y(max(period.start, years.lowerBound))
            let bottom = camera.y(min(period.end, years.upperBound))
            if index.isMultiple(of: 2) {
                let band = CGRect(x: 0, y: top, width: size.width, height: max(0, bottom - top))
                context.fill(Path(band), with: .color(Palette.fillQuiet.color))
            }
            // A band too short for its name, such as the edge of a period, shows no name.
            let room = Chronology.Chart.bandLabelTop + rowHeight - Chronology.Chart.rowPadding
            guard bottom - top >= room else { continue }
            context.draw(
                label(period.title),
                at: CGPoint(x: Layout.bandLabelLeading, y: top + Chronology.Chart.bandLabelTop), anchor: .topLeading)
        }
    }

    private func drawYears(in canvas: GraphicsContext, size: CGSize) {
        var context = canvas
        for year in stride(from: years.lowerBound / 10 * 10, through: years.upperBound, by: 10) {
            let y = pose.camera.y(year)
            // A year grows faint where the edge of the chart would cut it.
            let opacity = min(1, 4 * min(y, size.height - y) / rowHeight - 1) * (1 - pose.overview)
            guard opacity > 0 else { continue }
            context.opacity = opacity
            context.draw(
                label(String(year)).monospacedDigit(), at: CGPoint(x: Layout.tickWidth, y: y), anchor: .trailing)
        }
    }

    private func label(_ text: String) -> Text {
        Text(text)
            .font(Layout.chronologyYear.font(size: yearSize))
            .foregroundStyle(Palette.textSecondary)
    }

    private func drawLines(in canvas: GraphicsContext, size: CGSize) {
        let camera = pose.camera
        var context = canvas
        context.clip(
            to: Path(CGRect(x: camera.left, y: 0, width: max(0, camera.right - camera.left), height: size.height)))
        let reach = Layout.dotMarked / 2
        let window = lines.indices.compactMap { lane -> (x: CGFloat, line: ChronologyLine, ink: ChronologyInk)? in
            let x = camera.x(lane)
            guard x > camera.left - reach, x < camera.right + reach else { return nil }
            let line = lines[lane]
            return (x, line, ChronologyInk(plays: line.plays, weights: pose.ink(of: lane), overview: pose.overview))
        }
        for layer in 0...ChronologyInk.top {
            for (x, line, ink) in window where ink.layer == layer {
                draw(line, at: x, ink: ink, in: context)
                fill(
                    line.dots, at: x, ink: ink, colour: ink.colour(ink.dotAccent), opacity: ink.dotOpacity, in: context)
            }
        }
        // A favourite dot lies over every line and every other dot. Only the mark of the playing work covers it.
        for layer in 0...ChronologyInk.top {
            for (x, line, ink) in window where ink.layer == layer {
                fill(line.favourites, at: x, ink: ink, colour: Palette.favourite.color, opacity: 1, in: context)
            }
        }
        for (x, line, _) in window {
            guard let year = line.playingYear, pose.overview < 1 else { continue }
            context.opacity = 1 - pose.overview
            let centre = CGPoint(x: x, y: camera.y(year))
            context.fill(circle(centre, Layout.dotMarked), with: .color(Palette.backgroundGrouped.color))
            context.stroke(
                circle(centre, Layout.dotMarked - Layout.dotMarkedRing), with: .color(Palette.tint.color),
                lineWidth: Layout.dotMarkedRing)
        }
    }

    /// The life, and over it the active years. The dim part before them shows only on the composer in focus.
    private func draw(_ line: ChronologyLine, at x: CGFloat, ink: ChronologyInk, in canvas: GraphicsContext) {
        var context = canvas
        let width = ink.lineWidth
        for (index, segment) in line.segments.enumerated() {
            let opacity = index == 0 ? ink.lineOpacity(shaded: segment.dim) : ink.activeOpacity
            guard opacity > 0 else { continue }
            context.opacity = opacity
            let top = pose.camera.y(segment.from)
            let bar = CGRect(
                x: x - width / 2, y: top, width: width, height: max(width, pose.camera.y(segment.to) - top))
            context.fill(Capsule().path(in: bar), with: .color(ink.colour(ink.lineAccent)))
        }
    }

    private func fill(
        _ dots: [Int], at x: CGFloat, ink: ChronologyInk, colour: Color, opacity: CGFloat, in canvas: GraphicsContext
    ) {
        guard opacity > 0 else { return }
        var context = canvas
        context.opacity = opacity
        let centres = dots.map { CGPoint(x: x, y: pose.camera.y($0)) }
        guard ink.dotRing > 0 else {
            var path = Path()
            for centre in centres { path.addPath(circle(centre, ink.dotWidth)) }
            context.fill(path, with: .color(colour))
            return
        }
        // A focus dot sits on a ring of the ground, so that it stands off its line and off the dot before it.
        for centre in centres {
            let ground = circle(centre, ink.dotWidth + 2 * ink.dotRing)
            context.fill(ground, with: .color(Palette.backgroundGrouped.color))
            context.fill(circle(centre, ink.dotWidth), with: .color(colour))
        }
    }

    private func circle(_ centre: CGPoint, _ width: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: centre.x - width / 2, y: centre.y - width / 2, width: width, height: width))
    }
}

/// How the picture draws one composer. The playing composer lies on top, then the picked one, then the focus, then the
/// others. The ink goes softly from one kind to the next, so each value is a mix.
struct ChronologyInk: Equatable {
    /// The highest layer.
    static let top = 3

    var plays: Bool
    var weights: ChronologyPose.Weights
    /// 1 in the overview.
    var overview: CGFloat

    /// The composer has the dots and the dim early years of the focus. The composer last opened has neither.
    private var inFocus: CGFloat { weights.focus * (1 - overview) }

    var layer: Int { plays ? Self.top : weights.picked > 0 ? 2 : weights.focus > 0 ? 1 : 0 }

    var lineWidth: CGFloat {
        let rest = plays ? Layout.linePlaying : Self.mix(Layout.line, Layout.lineMarked, weights.focus)
        return Self.mix(rest, Layout.linePicked, weights.picked)
    }

    /// How far the line and the dots go from the quiet to the full ink.
    var lineAccent: CGFloat { min(1, weights.focus + weights.picked) }
    var dotAccent: CGFloat { min(1, inFocus + weights.picked) }

    var dotWidth: CGFloat { Self.mix(Layout.dot, Layout.dotFocus, dotAccent) }
    var dotRing: CGFloat { Self.mix(0, Layout.dotFocusRing, dotAccent) }

    /// The whole life. `shaded` is a line with active years, which lie over it in focus.
    func lineOpacity(shaded: Bool) -> CGFloat {
        let rest = Self.mix(1, Layout.lineDim, max(weights.dim, shaded ? inFocus : 0))
        return Self.mix(rest, 1, weights.picked)
    }

    var activeOpacity: CGFloat { inFocus }

    /// The overview draws only the favourite dots, which are never dim.
    var dotOpacity: CGFloat {
        Self.mix(Self.mix(1, Layout.dotDim, weights.dim), 1, weights.picked) * (1 - overview)
    }

    func colour(_ accent: CGFloat) -> Color {
        if plays { return Palette.tint.color }
        if accent <= 0 { return Palette.textTertiary.color }
        if accent >= 1 { return Palette.textPrimary.color }
        return Palette.textTertiary.color.mix(with: Palette.textPrimary.color, by: accent)
    }

    private static func mix(_ a: CGFloat, _ b: CGFloat, _ share: CGFloat) -> CGFloat { a + (b - a) * share }
}
