import Foundation

/// A licence text that ships inside the app with the code or the face that it covers.
struct BundledLicence: Identifiable, Hashable, Sendable {
    /// The code or face.
    let name: String
    /// The name of the licence, as its text names it.
    let licence: String
    /// The text file in the bundle, without its extension.
    let file: String
    var id: String { file }

    /// The MIT License asks that its notice goes with every copy of the code.
    static let code = [BundledLicence(name: "Yams", licence: "MIT License", file: "Yams-MIT")]
    /// The SIL Open Font License asks that its text goes with the font.
    static let fonts = [
        BundledLicence(name: "Wittgenstein", licence: "SIL Open Font License 1.1", file: "Wittgenstein-OFL")
    ]

    static func named(_ file: String) -> BundledLicence? {
        (code + fonts).first { $0.file == file }
    }

    var text: String {
        guard let url = Bundle.main.url(forResource: file, withExtension: "txt") else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}

/// The credits of the texts and pictures that Klassik fetched for people, for the Licences page.
struct Attributions: Equatable {
    /// One credit and the person whose page shows it.
    struct Line: Equatable, Hashable, Identifiable {
        var name: String
        var credit: PersonCredit
        var id: String { credit.url?.absoluteString ?? "\(name)|\(credit.text)" }
    }

    /// One line for each Wikipedia article, by person name.
    var texts: [Line]
    /// One line for each picture whose licence asks for a credit, by person name.
    var pictures: [Line]

    init(people: some Collection<PersonFacts>) {
        func lines(_ kind: PersonCredit.Kind, _ keep: (PersonCredit) -> Bool = { _ in true }) -> [Line] {
            var seen = Set<String>()
            return
                people
                .flatMap { facts in
                    facts.credits.filter { $0.kind == kind && keep($0) }.map { Line(name: facts.name, credit: $0) }
                }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .filter { seen.insert($0.id).inserted }
        }
        texts = lines(.text)
        pictures = lines(.picture, Self.asksForCredit)
    }

    /// False only for a public domain or CC0 picture. A credit with no readable licence stays, because the page
    /// must not drop a credit that the licence asks for.
    static func asksForCredit(_ credit: PersonCredit) -> Bool {
        let parts = credit.source(linked: true).components(separatedBy: ", ")
        guard parts.count > 1, let licence = parts.last?.lowercased() else { return true }
        return !["public domain", "pd", "cc0", "cc-zero"].contains { licence.hasPrefix($0) }
    }
}
