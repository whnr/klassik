import SwiftUI

/// The licence of the code and the face that ship in the app. The credits of texts, data and pictures stay
/// where each is used, on the person and work pages, so this page does not repeat them.
struct LicencesView: View {
    var body: some View {
        GroupedPageList {
            Section {
                Text(
                    "The licences of texts, data and pictures are shown where they are used. Pictures may be shown cropped."
                )
                .accessibilityIdentifier("licences-note")
            }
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
        }
        .pageTitle(L("Licences"))
    }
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
