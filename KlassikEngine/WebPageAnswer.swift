import Foundation

extension URLResponse {
    /// True when a web page answers an audio request, as a Wi-Fi login page does in place of the server. Every audio
    /// path asks here. The check names the web page types only: a server can send audio under any other type, such
    /// as `application/octet-stream`, and a Subsonic error body is JSON or XML.
    public var isWebPage: Bool {
        ["text/html", "application/xhtml+xml"].contains(mimeType?.lowercased())
    }
}
