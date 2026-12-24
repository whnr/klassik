import Testing

@testable import Klassik

struct OfflineLineTests {
    @Test func onlineHasNoLine() {
        #expect(OfflineState.online.line == nil)
    }

    @Test func oneLineNamesTheCauseAndTheAvailableChoice() {
        #expect(OfflineState.offline(.noNetwork).line == "This iPhone has no network.")
        #expect(OfflineState.offline(.serverDoesNotAnswer).line == "The server does not answer.")
        #expect(OfflineState.offline(.chosen).line == "Offline, as you chose.")
        #expect(OfflineState.offline(.noNetwork).action == "Stay Offline")
        #expect(OfflineState.offline(.chosen).action == "Go Online")
    }
}
