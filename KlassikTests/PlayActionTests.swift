import Testing

@testable import Klassik

struct PlayActionTests {
    @Test(arguments: [true, false])
    func aControlOfAnotherItemPlays(isPaused: Bool) {
        let action = PlayAction(isCurrent: false, isPaused: isPaused)
        #expect(action == .play)
        #expect(action.word() == "Play")
        #expect(action.word("Play from here") == "Play from here")
        #expect(action.symbol == "play")
        #expect(action.systemImage == "play.fill")
    }

    @Test func theControlOfThePlayingItemPauses() {
        let action = PlayAction(isCurrent: true, isPaused: false)
        #expect(action == .pause)
        #expect(action.word("Play from here") == "Pause")
        #expect(action.symbol == "pause")
        #expect(action.systemImage == "pause.fill")
    }

    @Test func theControlOfThePausedItemResumes() {
        let action = PlayAction(isCurrent: true, isPaused: true)
        #expect(action == .resume)
        #expect(action.word("Play from here") == "Resume")
        #expect(action.symbol == "play")
        #expect(action.systemImage == "play.fill")
    }
}
