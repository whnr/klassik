import Testing

@testable import Klassik

struct PlayerOverlayLayoutTests {
    @MainActor @Test func keyboardLeavesNoTabBarGapInThePlayer() {
        #expect(PlayerOverlayLayout.bottomInset(viewBottom: 840, tabTop: 791, keyboardVisible: false) == 49)
        #expect(PlayerOverlayLayout.bottomInset(viewBottom: 840, tabTop: 791, keyboardVisible: true) == 0)
    }
}
