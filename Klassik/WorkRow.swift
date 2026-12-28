import SwiftUI

struct WorkRow: View {
    @Environment(AppModel.self) private var model
    let work: WorkIndex.Work
    @ScaledMetric(space: .inGroup) private var gap: CGFloat

    var body: some View {
        if let album = work.albumKey.flatMap({ model.library.index.album($0) }) {
            NavigationLink(value: Page.album(album.id)) {
                VStack(alignment: .leading, spacing: gap) {
                    MarkedTitle(title: album.title, isFavourite: model.recordingOrder.isFavourite(album: album.id))
                        .ink()
                    Text(WorkIndex.Recording.count(album.tracks.count, .track))
                        .typeStyle(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                .rowDimmed(model.rowDimming.dims(.album(album.id)))
            }
            .itemActions(.album(album))
            .accessibilityIdentifier("album")
        } else {
            NavigationLink(value: Page.work(work.id)) {
                VStack(alignment: .leading, spacing: gap) {
                    MarkedTitle(title: work.title, isFavourite: model.recordingOrder.isFavourite(work))
                        .ink()
                    Text(Self.detail(of: work, composed: model.enrichment.composed(work)?.span.text))
                        .typeStyle(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                .rowDimmed(model.rowDimming.dims(.work(work.id)))
            }
            .workActions(work, order: model.recordingOrder)
            .accessibilityIdentifier("work")
        }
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
