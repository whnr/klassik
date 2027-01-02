import Testing

@testable import Klassik

struct OfflineLineTests {
    @Test func onlineHasNoLine() {
        #expect(OfflineState.online.line == nil)
    }

    @Test func oneLineNamesTheCauseAndTheAvailableChoice() {
        #expect(OfflineState.offline(.noNetwork).line == "No network.")
        #expect(OfflineState.offline(.serverDoesNotAnswer).line == "Server not answering.")
        #expect(OfflineState.offline(.chosen).line == "Offline.")
        #expect(OfflineState.offline(.noNetwork).action == "Stay Offline")
        #expect(OfflineState.offline(.chosen).action == "Go Online")
    }
}
