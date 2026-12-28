import SwiftUI
import UIKit

/// A cover slot of a fixed size. It shows the kept file at once, else a fixed placeholder, and asks for a missing
/// cover. A cover that arrives replaces the placeholder or the older cover in place, so the layout never moves
/// (ADR 0059).
struct CoverImage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var scale
    let song: Song?
    let points: CGFloat
    /// The cover of what plays loads in Low Data Mode too.
    var playback = false
    var opensWhole = false
    @State private var shown: Shown?
    @State private var whole: Whole?

    private struct Whole: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    private struct Shown {
        var slot: String
        var image: UIImage
    }

    private struct Load: Equatable {
        var slot: String
        var candidates: [String]
        var arrival: Int
        var pixels: Int
    }

    var body: some View {
        // An openable cover keeps the stored detail ready, so a tap needs no file or network load.
        let pixels = opensWhole ? CoverArt.storedPixels : Int((points * scale).rounded(.up))
        let covers = model.albumCovers
        let load = song.map {
            Load(
                slot: $0.id, candidates: covers.candidates(for: $0), arrival: covers.arrival(for: $0), pixels: pixels)
        }
        let cached = load?.candidates.first.flatMap { model.covers.image(hash: $0, pixels: pixels) }
        let visible = cached ?? ((playback || shown?.slot == song?.id) ? shown?.image : nil)
        Group {
            if opensWhole, let visible {
                Button {
                    whole = Whole(image: visible)
                } label: {
                    picture(visible)
                }
                .buttonStyle(.plain)
            } else if opensWhole {
                picture(nil)
                    .accessibilityElement()
            } else {
                picture(visible)
            }
        }
        .rowPicture()
        .task(id: load) { await show(load) }
        .fullScreenCover(item: $whole) { picture in
            WholePicture(
                image: picture.image, credit: nil,
                isPresented: Binding(get: { whole != nil }, set: { if !$0 { whole = nil } }),
                label: "Cover"
            )
            // The player tint must not change the person-picture viewer's ground or controls.
            .environment(\.paletteOverrides, [:])
            .tint(Palette.tint.color)
        }
    }

    // The slot is square wherever the cover shows. The image never sizes the slot.
    private func picture(_ visible: UIImage?) -> some View {
        Rectangle()
            .fill(Palette.fillQuiet)
            .overlay {
                if let visible {
                    Image(uiImage: visible)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "music.note")
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipped()
    }

    /// The best kept file shows. Without one, the cover goes to the front of the queue, and its arrival starts
    /// this task again.
    private func show(_ load: Load?) async {
        guard let load, let song else { return }
        for hash in load.candidates {
            if let image = model.covers.image(hash: hash, pixels: load.pixels) {
                shown = Shown(slot: load.slot, image: image)
                return
            }
            if let data = await model.albumArt.data(named: hash),
                let image = await CoverArt.square(data, to: load.pixels)
            {
                guard !Task.isCancelled else { return }
                model.covers.store(image, hash: hash, pixels: load.pixels)
                shown = Shown(slot: load.slot, image: image)
                return
            }
            guard !Task.isCancelled else { return }
        }
        model.albumCovers.request(song, playback: playback)
    }
}
