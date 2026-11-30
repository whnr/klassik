import KlassikEngine

/// The Lab starts with the app's sound so captures use the same fades until the tester changes them.
struct LabFadeSettings: Equatable {
    /// The seek modes as the Lab picker offers them. The silence length is a separate slider.
    enum Seek: String, CaseIterable, Identifiable {
        case today
        case silence
        case crossfade

        var id: String { rawValue }

        var title: String {
            switch self {
            case .today: "Today"
            case .silence: "Silence"
            case .crossfade: "Crossfade"
            }
        }
    }

    static let durationRange: ClosedRange<Double> = 0...300
    static let silenceRange: ClosedRange<Double> = 0...100
    static let defaultSilence = 50.0

    var outCurve: FadeCurve
    var inCurve: FadeCurve
    var outMilliseconds: Double
    var inMilliseconds: Double
    var seek: Seek
    var silenceMilliseconds = defaultSilence

    /// The sound of the app, `FadeOptions.spec`, as Lab controls.
    static let spec = LabFadeSettings()

    init() {
        let options = FadeOptions.spec
        outCurve = options.outCurve
        inCurve = options.inCurve
        outMilliseconds = options.outSeconds * 1000
        inMilliseconds = options.inSeconds * 1000
        switch options.seek {
        case .today: seek = .today
        case .silence(let seconds):
            seek = .silence
            silenceMilliseconds = seconds * 1000
        case .crossfade: seek = .crossfade
        }
    }

    /// The engine options. Each slider value is clamped to its range.
    var options: FadeOptions {
        FadeOptions(
            outCurve: outCurve, inCurve: inCurve, outSeconds: Self.seconds(outMilliseconds, in: Self.durationRange),
            inSeconds: Self.seconds(inMilliseconds, in: Self.durationRange), seek: seekMode)
    }

    private var seekMode: SeekMode {
        switch seek {
        case .today: .today
        case .silence: .silence(seconds: Self.seconds(silenceMilliseconds, in: Self.silenceRange))
        case .crossfade: .crossfade
        }
    }

    static func seconds(_ milliseconds: Double, in range: ClosedRange<Double>) -> Double {
        min(max(milliseconds, range.lowerBound), range.upperBound) / 1000
    }
}

extension FadeCurve {
    /// The name in the picker.
    var title: String {
        switch self {
        case .raisedCosine: "Raised cosine (today)"
        case .equalPower: "Equal power (sin/cos)"
        case .decibelLinear: "dB-linear to -60 dB"
        case .smootherstep: "Smootherstep"
        }
    }
}
