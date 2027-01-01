import SwiftUI

/// The About tab of a work page: the Wikipedia lead and its credits, or one line that says why there is none.
struct WorkAbout: View {
    let about: WorkArticles.About

    var body: some View {
        switch about {
        case .withoutID: line(L("The tags give this work no MusicBrainz ID, so Klassik finds no article."))
        case .pending: line(L("Klassik has not looked this work up yet."))
        case .withoutArticle: line(L("Wikipedia has no article for this MusicBrainz work."))
        case .article(let article, let id): text(article, musicBrainzID: id)
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .typeStyle(.subheadline)
            .foregroundStyle(Palette.textSecondary)
            .listRowSeparator(.hidden)
            .pageEdges(top: Layout.footTop)
            .accessibilityIdentifier("work-about-line")
    }

    @ViewBuilder private func text(_ article: WikipediaArticle, musicBrainzID: String) -> some View {
        let credits = [
            PersonCredit.wikipedia(article.url),
            PersonCredit(kind: .match, text: "MusicBrainz, CC0", url: MusicBrainz.workURL(id: musicBrainzID)),
        ]
        Section {
            Text(verbatim: article.text)
                .ink()
                .textSelection(.enabled)
                .listRowSeparator(.hidden)
                .pageEdges(top: Layout.sectionTop, bottom: Layout.rowPadding)
                .accessibilityIdentifier("work-about")
        }
        Section {
            SectionHeading("Credits")
            ForEach(credits, id: \.self) { credit in
                CreditRow(credit: credit)
                    .itemSeparator(first: credit == credits.first, last: credit == credits.last)
            }
        }
    }
}
