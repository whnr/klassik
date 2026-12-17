import SwiftUI

/// Every credit that Klassik owes in one place: the code and the face that ship in the app, the data sources,
/// one line for each Wikipedia article and for each picture whose licence asks for a credit. A person page shows
/// the same credits for its own person.
struct LicencesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let attributions = Attributions(people: model.people.cache.people.values)
        GroupedPageList {
            Section {
                ForEach(BundledLicence.code) { LicenceRow(licence: $0) }
            } header: {
                SectionHeading("Code")
            }
            Section {
                ForEach(BundledLicence.fonts) { LicenceRow(licence: $0) }
            } header: {
                SectionHeading("Fonts")
            }
            Section {
                SourceRow(name: "Wikidata", licence: "CC0", url: Self.wikidataLicence)
                    .accessibilityIdentifier("source-wikidata")
                SourceRow(name: "MusicBrainz", licence: "CC0", url: Self.musicBrainzLicence)
                    .accessibilityIdentifier("source-musicbrainz")
                ForEach(attributions.texts) { line in
                    AttributionRow(line: line)
                        .accessibilityIdentifier("attribution-text")
                }
            } header: {
                SectionHeading("Texts and data")
            }
            if !attributions.pictures.isEmpty {
                Section {
                    ForEach(attributions.pictures) { line in
                        AttributionRow(line: line)
                            .accessibilityIdentifier("attribution-picture")
                    }
                } header: {
                    SectionHeading("Pictures")
                }
            }
        }
        .pageTitle(L("Licences"))
    }

    static let wikidataLicence = URL(string: "https://www.wikidata.org/wiki/Wikidata:Licensing")!
    static let musicBrainzLicence = URL(string: "https://musicbrainz.org/doc/About/Data_License")!
}

/// The name of the code or face, and its licence. A tap opens the full text.
private struct LicenceRow: View {
    let licence: BundledLicence

    var body: some View {
        NavigationLink(value: Page.licence(licence.file)) {
            LabeledContent {
                Text(verbatim: licence.licence)
                    .foregroundStyle(Palette.textSecondary)
            } label: {
                Text(verbatim: licence.name).foregroundStyle(.primary)
            }
        }
        .accessibilityIdentifier("licence-\(licence.name)")
    }
}

/// A data source with its licence and a link to its licence page.
private struct SourceRow: View {
    let name: String
    let licence: String
    let url: URL

    var body: some View {
        Link(destination: url) {
            CreditLines(name: name, lead: Text(verbatim: "\(licence)."), link: L("Licence"))
        }
    }
}

/// The person, then the credit line of their article or picture as the person page words it.
private struct AttributionRow: View {
    let line: Attributions.Line

    var body: some View {
        let lead = Text(verbatim: "\(line.credit.source(linked: true)).")
        if let url = PersonFactsService.trusted(line.credit.url) {
            Link(destination: url) {
                CreditLines(name: line.name, lead: lead, link: line.credit.linkLabel(url))
            }
        } else {
            CreditLines(name: line.name, lead: lead, link: nil)
        }
    }
}

/// A name over a credit line, whose last words are the link in the one link style.
private struct CreditLines: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let name: String
    let lead: Text
    let link: String?

    var body: some View {
        VStack(alignment: .leading) {
            Text(verbatim: name).foregroundStyle(.primary)
            credit.typeStyle(Layout.footnote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var credit: Text {
        let lead = lead.foregroundStyle(Palette.textPrimary.color)
        guard let link else { return lead }
        let label = Text(LinkStyle(contrast: contrast).link(AttributedString(link), to: nil))
        return Text("\(lead) \(label)")
    }
}

/// The full text of one licence.
struct LicenceTextView: View {
    let licence: BundledLicence

    var body: some View {
        GroupedPageList {
            Section {
                Text(verbatim: licence.text)
                    .typeStyle(.footnote)
                    .ink()
                    .textSelection(.enabled)
                    .accessibilityIdentifier("licence-text")
            }
        }
        .pageTitle(licence.name)
    }
}
