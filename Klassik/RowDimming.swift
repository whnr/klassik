import SwiftUI

/// Which rows dim: offline, a row with nothing on this iPhone inside it (ADR 0061). Online no row carries a mark.
/// A dimmed row keeps its place and its taps.
struct RowDimming {
    let offline: OfflineState
    let onThisIPhone: OnThisIPhone
    let index: WorkIndex

    /// A row stands for the page that it opens. A page that names no music, such as a role, never dims.
    func dims(_ page: Page) -> Bool {
        guard offline.isOffline else { return false }
        switch page {
        case .composer(let name), .performer(let name):
            return !onThisIPhone.hasAny(person: name)
        case .work(let id):
            guard let work = index.work(id) else { return false }
            return !onThisIPhone.hasAny(work)
        case .album(let key):
            guard let album = index.album(key) else { return false }
            return !onThisIPhone.hasAny(album)
        case .recording(let workID, let recordingID):
            guard let recording = index.work(workID)?.recordings.first(where: { $0.id == recordingID })
            else { return false }
            return !onThisIPhone.isWhole(recording)
        default:
            return false
        }
    }

    /// The row of a set holds its works.
    func dims(_ works: [WorkIndex.Work]) -> Bool {
        offline.isOffline && !works.contains { onThisIPhone.hasAny($0) }
    }

    /// The IDs of the tracks whose movement rows dim on the page of a recording or album.
    func dimmedTracks(of recording: WorkIndex.Recording) -> Set<String> {
        offline.isOffline ? onThisIPhone.missingTracks(of: recording) : []
    }
}

extension AppModel {
    var rowDimming: RowDimming {
        RowDimming(offline: displayedOffline, onThisIPhone: onThisIPhone, index: library.index)
    }
}

extension EnvironmentValues {
    /// True inside a dimmed row: covers and faces fade.
    @Entry var isRowDimmed = false
}

extension View {
    /// Dims the content of a row, as specimen.css `.off` does, and lets VoiceOver say why. It goes inside the link or
    /// button of the row, which reads its content as one label. A control with a label of its own adds
    /// `RowDimming.spoken` to it.
    func rowDimmed(_ isDimmed: Bool) -> some View {
        overlay {
            if isDimmed {
                Color.clear
                    .accessibilityElement()
                    .accessibilityLabel(RowDimming.spoken)
                    .allowsHitTesting(false)
            }
        }
        .rowInkDimmed(isDimmed)
    }

    /// The dimmed look without the words, for a row that speaks them itself.
    func rowInkDimmed(_ isDimmed: Bool) -> some View {
        transformEnvironment(\.self) { environment in
            guard isDimmed else { return }
            // The player wash can hold its own colours, so the quiet colour resolves where the row stands.
            let quiet = Palette.textTertiary.resolve(in: environment)
            environment.paletteOverrides[.textPrimary] = quiet
            environment.paletteOverrides[.textSecondary] = quiet
            environment.isRowDimmed = true
        }
    }

    /// The picture of a row, faded while the row is dimmed.
    func rowPicture() -> some View { modifier(RowPicture()) }
}

extension RowDimming {
    static var spoken: String { L("Not on this iPhone") }
}

private struct RowPicture: ViewModifier {
    @Environment(\.isRowDimmed) private var isDimmed

    func body(content: Content) -> some View {
        content.opacity(isDimmed ? Layout.dimmedPicture : 1)
    }
}
