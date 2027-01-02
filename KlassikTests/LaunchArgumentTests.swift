import Testing

@testable import Klassik

struct LaunchArgumentTests {
    /// The walk writes these names as text. An unknown argument does nothing, so a rename shows as a wrong screen.
    @Test func theNamesOfTheWalkStay() {
        #expect(
            Set(LaunchArgument.allCases.map(\.rawValue)) == [
                "-resetServer", "-walkSignIn", "-hideTips", "-showTips", "-tipRules", "-traceBackSlide",
                "-slowTimelineEntry", "-holdUndo", "-pinScrub", "-darkRoom", "-darkPicture", "-holdLookups",
                "-noNetwork", "-meteredNetwork", "-slowMusic", "-offlineFavourites", "-slowFirstAnswer",
                "-foregroundDownloads",
            ])
        #expect(
            Set(LaunchVariable.allCases.map(\.rawValue)) == [
                "KLASSIK_SERVER_URL", "KLASSIK_USERNAME", "KLASSIK_PASSWORD", "KLASSIK_MUSICBRAINZ_STUB",
                "KLASSIK_PERSON_STUB", "KLASSIK_ARTICLE_TRACE",
            ])
    }

    @Test func anArgumentReadsTheValueAfterIt() {
        let arguments = ["Klassik", "-pinScrub", "0.5"]
        #expect(LaunchArgument.pinScrub.isSet(in: arguments))
        #expect(LaunchArgument.pinScrub.value(in: arguments) == "0.5")
        #expect(!LaunchArgument.holdUndo.isSet(in: arguments))
        #expect(LaunchArgument.holdUndo.value(in: arguments) == nil)
        #expect(LaunchArgument.pinScrub.value(in: ["Klassik", "-pinScrub"]) == nil)
    }
}
