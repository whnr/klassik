import SwiftUI

/// The Credits section of the About tab of a person or a work.
struct CreditsSection: View {
    let credits: [PersonCredit]

    var body: some View {
        Section {
            SectionHeading("Credits")
            ForEach(credits, id: \.self) { credit in
                CreditRow(credit: credit)
                    .itemSeparator(first: credit == credits.first, last: credit == credits.last)
            }
        }
    }
}

/// One credit line as in the specimen: the source, then its link in the one link style.
struct CreditRow: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let credit: PersonCredit

    var body: some View {
        if let url = credit.link {
            Link(destination: url) { line(link: credit.linkLabel(url)) }
                .accessibilityIdentifier("credit-\(credit.kind.rawValue)")
        } else {
            line(link: nil)
        }
    }

    private func line(link: String?) -> some View {
        words(link: link)
            .typeStyle(Layout.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    private func words(link: String?) -> Text {
        let lead = Text(credit.lead(linked: link != nil)).foregroundStyle(Palette.textPrimary.color)
        guard let link else { return lead }
        let label = Text(LinkStyle(contrast: contrast).link(AttributedString(link), to: nil))
        return Text("\(lead) \(label)")
    }
}
