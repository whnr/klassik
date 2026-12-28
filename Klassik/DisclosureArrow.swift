import SwiftUI

/// The one arrow of everything that opens, `ICON.chevron` of the specimen. A row that places its arrow itself, or
/// turns it, draws this one.
struct DisclosureArrow: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .typeStyle(.footnote)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.textTertiary)
    }
}
