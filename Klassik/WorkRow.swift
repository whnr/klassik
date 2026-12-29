import SwiftUI

struct WorkRow: View {
    let work: WorkIndex.Work

    var body: some View {
        WorkLink(work: work) { WorkRowLabel(work: work) }
    }

    /// The one line under the title: when the work was composed, then the recordings, as
    /// "Composed 1844, 1 recording". The track titles stay on the work page: in a list they
    /// repeat the title or name one movement.
    nonisolated static func detail(of work: WorkIndex.Work, composed: String?) -> String {
        let recordings = WorkIndex.Recording.count(work.recordings.count, .recording)
        guard let composed else { return recordings }
        return L("Composed\u{00A0}\(composed), \(recordings)")
    }
}

/// The link of a work with its actions. A work that is a whole album opens the album.
struct WorkLink<Label: View>: View {
    @Environment(AppModel.self) private var model
    let work: WorkIndex.Work
    @ViewBuilder let label: Label

    var body: some View {
        if let album = model.library.index.album(of: work) {
            NavigationLink(value: Page.album(album.id)) { label }
                .itemActions(.album(album))
                .accessibilityIdentifier("album")
        } else {
            NavigationLink(value: Page.work(work.id)) { label }
                .workActions(work, order: model.recordingOrder)
                .accessibilityIdentifier("work")
        }
    }
}

/// The title and the line under it, without the link.
struct WorkRowLabel: View {
    @Environment(AppModel.self) private var model
    let work: WorkIndex.Work
    @ScaledMetric(space: .inGroup) private var gap: CGFloat

    var body: some View {
        if let album = model.library.index.album(of: work) {
            VStack(alignment: .leading, spacing: gap) {
                MarkedTitle(title: album.title, isFavourite: model.recordingOrder.isFavourite(album: album.id))
                    .ink()
                Text(WorkIndex.Recording.count(album.tracks.count, .track))
                    .typeStyle(.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
            .rowDimmed(model.rowDimming.dims(.album(album.id)))
        } else {
            VStack(alignment: .leading, spacing: gap) {
                MarkedTitle(title: work.title, isFavourite: model.recordingOrder.isFavourite(work))
                    .ink()
                Text(WorkRow.detail(of: work, composed: model.enrichment.composed(work)?.span.text))
                    .typeStyle(.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
            .rowDimmed(model.rowDimming.dims(.work(work.id)))
        }
    }
}
