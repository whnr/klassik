import Foundation
import Testing

@testable import Klassik

/// The licence texts that the Licences page opens.
struct LicencesTests {
    @Test func bundlesTheTextOfEachLicence() {
        #expect(BundledLicence.code.map(\.name) == ["Yams"])
        #expect(BundledLicence.fonts.map(\.name) == ["Wittgenstein"])
        for licence in BundledLicence.code + BundledLicence.fonts {
            #expect(!licence.text.isEmpty, "\(licence.name)")
            #expect(BundledLicence.named(licence.file) == licence)
        }
        #expect(BundledLicence.code[0].text.contains("Copyright (c) 2016 JP Simard."))
    }

    /// The page wraps the text to its width, so a hard break inside a paragraph shows as a ragged line.
    @Test func keepsEachParagraphOfTheMITTextOnOneLine() {
        let paragraphs = BundledLicence.code[0].text.split(separator: "\n", omittingEmptySubsequences: true)
        #expect(paragraphs.count == 5)
        #expect(paragraphs.contains { $0.hasPrefix("Permission is hereby granted") && $0.hasSuffix("conditions:") })
    }
}
