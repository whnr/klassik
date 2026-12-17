import Foundation
import Testing

@testable import Klassik

/// The credits that the Licences page collects from the person facts on the device.
struct AttributionsTests {
    static func person(
        _ name: String, qid: String, article: String? = nil, picture: String? = nil, file: String? = nil
    ) -> PersonFacts {
        var facts = PersonFacts(qid: qid, name: name)
        facts.credits.append(
            PersonCredit(kind: .facts, text: "Wikidata, CC0", url: URL(string: "https://www.wikidata.org/wiki/\(qid)")))
        if let article {
            facts.credits.append(
                PersonCredit(
                    kind: .text, text: "Wikipedia, CC BY-SA 4.0",
                    url: URL(string: "https://en.wikipedia.org/wiki/\(article)")))
        }
        if let picture {
            facts.credits.append(
                PersonCredit(
                    kind: .picture, text: picture,
                    url: URL(string: "https://commons.wikimedia.org/wiki/File:\(file ?? name).jpg")))
        }
        return facts
    }

    @Test func listsOneArticleForEachPersonFromAToZ() {
        let people = [
            Self.person("Philip Glass", qid: "Q189729", article: "Philip_Glass"),
            Self.person("Arvo Pärt", qid: "Q178522", article: "Arvo_P%C3%A4rt"),
            Self.person("Anonymous IV", qid: "Q1"),
        ]
        let texts = Attributions(people: people).texts
        #expect(texts.map(\.name) == ["Arvo Pärt", "Philip Glass"])
        #expect(texts.allSatisfy { $0.credit.kind == .text })
    }

    @Test func listsAnArticleOnce() {
        let glass = Self.person("Philip Glass", qid: "Q189729", article: "Philip_Glass")
        var twin = glass
        twin.qid = "Q2"
        #expect(Attributions(people: [glass, twin]).texts.count == 1)
    }

    @Test func listsOnlyPicturesWhoseLicenceAsksForACredit() {
        let people = [
            Self.person("Philip Glass", qid: "Q189729", picture: "Pasquale Salerno, CC BY-SA 2.0, Wikimedia Commons"),
            Self.person(
                "Johann Sebastian Bach", qid: "Q1339",
                picture: "Elias Gottlob Haussmann, Public domain, Wikimedia Commons"),
            Self.person("Zelenka", qid: "Q3", picture: "Someone, CC0, Wikimedia Commons"),
            Self.person("György Ligeti", qid: "Q154", picture: "Eric Koch, CC BY-SA 3.0 nl, Wikimedia Commons"),
            Self.person("Nadia Boulanger", qid: "Q4", picture: "Unknown author, Wikimedia Commons"),
        ]
        let pictures = Attributions(people: people).pictures
        #expect(pictures.map(\.name) == ["György Ligeti", "Nadia Boulanger", "Philip Glass"])
    }

    @Test(arguments: [
        ("A, CC BY-SA 2.0, Wikimedia Commons", true),
        ("A, CC BY 4.0, Wikimedia Commons", true),
        ("A, FAL, Wikimedia Commons", true),
        ("Smith, John, Wikimedia Commons", true),
        ("Unknown author, Wikimedia Commons", true),
        ("A, Public domain, Wikimedia Commons", false),
        ("A, PD-old, Wikimedia Commons", false),
        ("A, CC0, Wikimedia Commons", false),
    ])
    func asksForACredit(text: String, credit: Bool) {
        #expect(Attributions.asksForCredit(PersonCredit(kind: .picture, text: text, url: nil)) == credit)
    }

    @Test func bundlesTheTextOfEachLicence() {
        #expect(BundledLicence.code.map(\.name) == ["Yams"])
        #expect(BundledLicence.fonts.map(\.name) == ["Wittgenstein"])
        for licence in BundledLicence.code + BundledLicence.fonts {
            #expect(!licence.text.isEmpty, "\(licence.name)")
            #expect(BundledLicence.named(licence.file) == licence)
        }
        #expect(BundledLicence.code[0].text.contains("Copyright (c) 2016 JP Simard."))
    }
}
