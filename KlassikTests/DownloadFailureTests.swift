import Foundation
import KlassikEngine
import Testing

@testable import Klassik

struct DownloadFailureTests {
    @Test func aURLErrorShowsCodeAndName() {
        #expect(DownloadFailure.text(for: URLError(.timedOut)) == "-1001 timed out")
        #expect(DownloadFailure.text(for: URLError(.cannotParseResponse)) == "-1017 cannot parse response")
    }

    @Test func anUnknownURLCodeStillShowsItsNumber() {
        let error = NSError(domain: NSURLErrorDomain, code: -1999)
        #expect(DownloadFailure.text(for: error) == "-1999 network error")
    }

    @Test func aServerAnswerShowsTheStatus() {
        #expect(DownloadFailure.text(for: SubsonicError.http(status: 503)) == "HTTP 503")
    }

    /// A download can share the transfer that plays, so it can end with a failure of the engine.
    @Test func anEngineFailureShowsItsWords() {
        #expect(DownloadFailure.text(for: TrackTransfer.Failure.http(503)) == "HTTP 503")
        #expect(DownloadFailure.text(for: TrackTransfer.Failure.truncated) == "The server stopped sending this track.")
    }

    /// The row has room for one short line, in each language.
    @Test func aFullDeviceShowsAShortText() {
        #expect(DownloadFailure.text(for: TrackTransfer.Failure.storage) == "not enough space")
        #expect(Localization.shared.string("not enough space", in: .german) == "zu wenig Platz")
    }

    /// A download that loads its own file gets the error of the system, in the form of the part that wrote.
    @Test(
        arguments: [
            POSIXError(.ENOSPC), CocoaError(.fileWriteOutOfSpace), URLError(.cannotWriteToFile),
            URLError(.cannotCreateFile, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)]),
        ] as [any Error])
    func aFullDeviceShowsTheSameTextForEachSystemError(error: any Error) {
        #expect(DownloadFailure.text(for: error) == "not enough space")
        #expect(ServerTrouble(error) == nil)
    }

    @Test func anotherFileErrorKeepsItsCode() {
        #expect(DownloadFailure.text(for: CocoaError(.fileWriteNoPermission)) == "NSCocoaErrorDomain 513")
        #expect(DownloadFailure.text(for: URLError(.cannotCreateFile)) == "-3000 network error")
    }

    @Test func aLoginPageShowsAShortText() {
        #expect(DownloadFailure.text(for: SubsonicError.notSubsonic) == "bad response")
    }

    @Test func theTextIsShortEnoughForOneLine() {
        #expect(DownloadFailure.text(for: URLError(.serverCertificateUntrusted)).count <= 30)
    }

    @Test func theLogLineHoldsNoLoginDetails() {
        let url = URL(string: "https://music.example/rest/stream?u=flo&t=SECRETTOKEN&s=SALT123&id=a")!
        let error = URLError(
            .timedOut,
            userInfo: [NSURLErrorFailingURLErrorKey: url, "NSErrorFailingURLStringKey": url.absoluteString])
        let text = DownloadFailure.logText(for: error, song: "a")
        for secret in ["SECRETTOKEN", "SALT123", "u=flo", "?"] {
            #expect(!text.contains(secret), "log holds \(secret)")
        }
        #expect(text.contains("-1001"))
        #expect(text.contains("music.example"))
    }

    @Test func theLogLineNamesTheFileOfAFileError() {
        let file = URL(filePath: "/private/var/mobile/Library/downloads/abc123.flac")
        let error = CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: file.path()])
        let text = DownloadFailure.logText(for: error, song: "a")
        #expect(text.contains("516"))
        #expect(text.contains("abc123.flac"))
        #expect(!text.contains("/private/var"))
    }
}
