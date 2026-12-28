import SwiftUI

/// The credit under the whole picture: author and licence, then "File page" in the one link style.
private struct PictureCredit: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let credit: PersonCredit

    var body: some View {
        words(text)
            .accessibilityIdentifier("whole-picture-credit")
    }

    /// Only the words "File page" are the link, as in the specimen; the author and licence are plain text.
    private var text: Text {
        guard let url = PersonFactsService.trusted(credit.url) else { return Text(credit.text) }
        let file = LinkStyle(contrast: contrast).link(AttributedString(L("File page")), to: url)
        return Text(AttributedString("\(credit.source(linked: true)). ") + file)
    }

    private func words(_ text: Text) -> some View {
        text
            .typeStyle(.footnote)
            .foregroundStyle(Palette.textPrimary)
            .multilineTextAlignment(.center)
    }
}

/// The whole picture with its credit, full screen. A swipe down or the system close button closes it, as for any
/// full-screen overlay. Flo chose this over the specimen's sheet with Done.
struct WholePicture: View {
    /// A flick that would carry the picture this far closes it.
    static let closeDistance = 120.0

    let image: UIImage
    let credit: PersonCredit?
    @Binding var isPresented: Bool
    var label = "Whole picture"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag = CGFloat.zero
    @State private var height = CGFloat.zero

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.m.points) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(Text(LocalizedStringKey(label)))
                if let credit {
                    PictureCredit(credit: credit)
                        .padding(.horizontal, Space.l.points)
                }
            }
            .padding(.vertical, Space.l.points)
            .offset(y: drag)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                height = $0
            }
            .background(Palette.backgroundPage)
            .contentShape(Rectangle())
            .gesture(close)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { isPresented = false }
                        .accessibilityIdentifier("whole-picture-close")
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .accessibilityIdentifier("whole-picture")
    }

    /// The picture follows the finger down. It then returns, or leaves, at the speed of the finger.
    private var close: some Gesture {
        DragGesture()
            .onChanged { drag = max(0, $0.translation.height) }
            .onEnded { value in
                let lift = PullLift(pull: value.translation.height, speed: value.velocity.height)
                let leaves = lift.leaves(fling: Self.closeDistance)
                // iOS slides the cover out from rest, so the picture goes on by itself. With Reduce Motion it stays.
                let rest = leaves ? lift.pull + (reduceMotion ? 0 : height) : 0
                withAnimation(
                    Motion.rise.animation(from: lift.pull, to: rest, speed: lift.speed, reduceMotion: reduceMotion)
                ) { drag = rest }
                if leaves { isPresented = false }
            }
    }
}
