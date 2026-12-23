import Testing
import UIKit

@testable import Klassik

@MainActor
struct PlacePicturesTests {
    private func look(_ style: UIUserInterfaceStyle) -> PlacePictures.Look {
        PlacePictures.Look(style: style, contrast: .normal, textSize: .large, side: .right, accent: .claret)
    }

    @Test func aPlaceKeepsItsPictureUntilTheLookChanges() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let page = try #require(scene.windows.first?.rootViewController?.view)
        var pictures = PlacePictures()
        #expect(pictures.picture(of: .library, look: look(.light)) == nil)
        pictures.take(of: page, place: .library, look: look(.light))
        let picture = try #require(pictures.picture(of: .library, look: look(.light)))
        #expect(picture.bounds.size == page.bounds.size)
        #expect(pictures.picture(of: .search, look: look(.light)) == nil)
        #expect(pictures.picture(of: .library, look: look(.dark)) == nil, "A light picture shows in a dark app")
    }
}
