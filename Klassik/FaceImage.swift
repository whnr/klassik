import SwiftUI

/// A round picture of a person. It shows the kept picture at once, else the initials, and never waits for the
/// network (ADR 0059).
struct FaceImage: View {
    @Environment(AppModel.self) private var model
    let person: Person
    var initialsSize: CGFloat? = nil
    @State private var loaded: UIImage?

    private var portrait: PersonPortrait? { model.people.facts(of: person)?.portrait }

    var body: some View {
        let portrait = portrait
        let image = PortraitLoader.readySmall(portrait) ?? loaded
        Circle()
            .fill(Palette.fillQuiet)
            .overlay(alignment: .top) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    // A drawn text, not a Text view: UI tests list every Text of a scroll strip, also in hidden
                    // views, and the initials of a card beyond the strip edge are no screen text.
                    let initials = Text(verbatim: Self.initials(of: person.tag))
                        .font(initialsSize.map { .system(size: $0) } ?? .footnote)
                        .foregroundStyle(Palette.textSecondary)
                    Canvas { context, size in
                        context.draw(initials, at: CGPoint(x: size.width / 2, y: size.height / 2))
                    }
                }
            }
            .clipShape(Circle())
            .rowPicture()
            .accessibilityHidden(true)
            .task(id: portrait.map { "\(PortraitLoader.smallRevision($0)) \($0.url.absoluteString)" }) {
                guard let portrait, let found = await PortraitLoader.small(portrait), !Task.isCancelled else { return }
                loaded = found
            }
    }

    /// The capital letters that start the words of a name, at most two.
    static func initials(of name: String) -> String {
        String(name.split(separator: " ").compactMap { $0.first.flatMap { $0.isUppercase ? $0 : nil } }.prefix(2))
    }
}
