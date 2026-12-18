import SwiftUI
import Testing
import UIKit

@testable import Klassik

@MainActor
struct TrailingValueTests {
    @MainActor private final class Frames {
        var name = CGRect.null
        var count = CGRect.null
    }

    private func layOut(
        name: String, count: String, width: CGFloat, alignment: VerticalAlignment = .firstTextBaseline
    ) async throws -> Frames {
        let frames = Frames()
        let line = LabeledContent {
            Text(verbatim: count).onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                frames.count = $0
            }
        } label: {
            Text(verbatim: name).onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                frames.name = $0
            }
        }
        .labeledContentStyle(TrailingValue(alignment: alignment))
        .frame(width: width)
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 400)
        window.rootViewController = UIHostingController(rootView: line)
        window.isHidden = false
        defer { window.isHidden = true }
        for _ in 0..<100 where frames.count.isNull || frames.name.isNull {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        return frames
    }

    @Test func aWrappedNameKeepsTheCountInItsOwnColumn() async throws {
        let short = try await layOut(name: "Robert Wolf", count: "1 recording", width: 320)
        let long = try await layOut(
            name: "Berlin Radio Symphony Orchestra and the Fixture Choir", count: "6 recordings", width: 320)
        #expect(!short.count.isNull && !long.count.isNull)
        #expect(long.name.height > short.name.height, "The long name does not wrap")
        #expect(long.count.minY < long.name.midY, "The count drops under the name")
        #expect(long.name.maxX <= long.count.minX)
        #expect(abs(long.count.maxX - short.count.maxX) < 0.5)
    }

    @Test func aCountWiderThanItsColumnWrapsUnderTheName() async throws {
        let line = try await layOut(
            name: "Berlin Radio Symphony Orchestra", count: "12 of 340 recordings match in this library", width: 320)
        #expect(!line.count.isNull)
        #expect(line.count.minY >= line.name.maxY)
        #expect(abs(line.count.maxX - 320) < 0.5)
    }

    @Test func aCompactCountCentresBesideSingleLineAndWrappedNames() async throws {
        let short = try await layOut(name: "Robert Wolf", count: "6 recordings", width: 320, alignment: .center)
        let long = try await layOut(
            name: "Berlin Radio Symphony Orchestra and the Fixture Choir", count: "6 recordings", width: 320,
            alignment: .center)
        #expect(!short.count.isNull && !short.name.isNull && !long.count.isNull && !long.name.isNull)
        #expect(long.name.height > short.name.height, "The long name does not wrap")
        for line in [short, long] {
            #expect(abs(line.name.midY - line.count.midY) < 0.5)
            #expect(line.name.maxX <= line.count.minX)
        }
        #expect(abs(short.count.maxX - long.count.maxX) < 0.5)
    }
}
