import Foundation
import SwiftUI

/// The public server that a listener can try without a server of their own (CONTEXT.md: Sample server). Every listener
/// shares its one account, so `SubsonicClient` sends it no write and reads no queue, star or play from it.
enum SampleServer {
    /// The build settings of `Config/Klassik.xcconfig` arrive under these keys of Info.plist.
    static let addressKey = "KlassikSampleServerURL"
    static let usernameKey = "KlassikSampleServerUsername"
    static let passwordKey = "KlassikSampleServerPassword"

    /// The login that the build holds. Nil unless all three values are there; Welcome then does not offer the server.
    static func login(in info: [String: Any]?) -> ServerCredentials? {
        guard let address = info?[addressKey] as? String, let url = ServerCredentials.normalizedURL(from: address),
            let username = info?[usernameKey] as? String, !username.isEmpty,
            let password = info?[passwordKey] as? String, !password.isEmpty
        else { return nil }
        return ServerCredentials(url: url, username: username, password: password, isSample: true)
    }

    /// The client did not send a call, because the sample server must not get it. What the call holds stays on this
    /// iPhone.
    struct Refusal: Error {}
}

/// The quiet way from the sample server to Connect, on the Library.
struct ConnectOwnServerLine: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator

    var body: some View {
        if model.credentials?.isSample == true {
            Button {
                navigator.open(.connect, in: .library)
            } label: {
                Text("Connect Your Own Server")
                    .typeStyle(Layout.offlineLine)
                    .linkStyle()
                    .keepsEveryLine()
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .listRowSeparator(.hidden)
            .pageEdges(bottom: Layout.offlineBottom)
            .accessibilityIdentifier("connect-own-server")
        }
    }
}
