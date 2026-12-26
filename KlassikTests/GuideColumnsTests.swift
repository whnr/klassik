import SwiftUI
import Testing
import UIKit

@testable import Klassik

@MainActor
struct GuideColumnsTests {
    @MainActor private final class Frames {
        var name = CGRect.null
        var count = CGRect.null
    }

    /// The width that a guide row has on the phone of the walk.
    private let phone: CGFloat = 330

    private func layOut(name: String, count: String, width: CGFloat, size: DynamicTypeSize) async throws -> Frames {
        let frames = Frames()
        let line = GuideColumns {
            Text(verbatim: name)
                .typeStyle(Layout.guideTag)
                .keepsEveryLine()
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: {
                    frames.name = $0
                }
        } count: {
            Text(verbatim: count)
                .typeStyle(Layout.guideCount)
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: {
                    frames.count = $0
                }
        }
        .frame(width: width)
        .dynamicTypeSize(size)
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 800)
        window.rootViewController = UIHostingController(rootView: line)
        window.isHidden = false
        defer { window.isHidden = true }
        for _ in 0..<100 where frames.count.isNull || frames.name.isNull {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(!frames.count.isNull && !frames.name.isNull)
        return frames
    }

    @Test func theCountStandsBesideTheTextAtTheStandardSize() async throws {
        let line = try await layOut(name: "Composer", count: "60 of 62", width: phone, size: .large)
        #expect(line.name.maxX <= line.count.minX)
        #expect(abs(line.name.midY - line.count.midY) < 0.5)
        #expect(abs(line.count.maxX - phone) < 0.5)
    }

    @Test(arguments: ["Composer", "Movement", "Komponist", "Satznummer"])
    func aShortCountStandsUnderAWholeWordAtTheLargestSize(word: String) async throws {
        let line = try await layOut(name: word, count: "8 of 8", width: phone, size: .accessibility5)
        let free = try await layOut(name: word, count: "8 of 8", width: 1200, size: .accessibility5)
        #expect(line.count.minY >= line.name.maxY, "The count stands beside the text")
        #expect(abs(line.count.minX - line.name.minX) < 0.5)
        #expect(abs(line.name.height - free.name.height) < 0.5, "The word breaks")
    }
}
