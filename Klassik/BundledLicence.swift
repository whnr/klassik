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
