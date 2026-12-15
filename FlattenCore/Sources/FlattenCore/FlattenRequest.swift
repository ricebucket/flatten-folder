import Foundation

/// The message the Finder extension sends the app: `flattenfolder://flatten?path=<folder path>`.
///
/// The extension is sandboxed and can't move files, so it only names the folder; the app (which
/// always asks for confirmation first) does the work.
public enum FlattenRequest {
    public static let scheme = "flattenfolder"
    static let action = "flatten"

    /// Characters left as-is in the encoded path. Everything else, including "&", "=", "+", "#"
    /// and non-ASCII letters, is percent-encoded.
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/")

    public static func url(for folder: URL) -> URL? {
        let path = PathUtilities.cleanPath(folder)
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        return URL(string: "\(scheme)://\(action)?path=\(encoded)")
    }

    /// The folder a request URL names, or nil if `url` isn't a well-formed request.
    public static func folder(from url: URL) -> URL? {
        guard url.scheme?.lowercased() == scheme,
              url.host(percentEncoded: false)?.lowercased() == action,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let encoded = components.percentEncodedQueryItems?.first(where: { $0.name == "path" })?.value,
              let path = encoded.removingPercentEncoding,
              path.hasPrefix("/"), isPlainPath(path)
        else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Finder always names a folder by a plain path. A NUL would cut the path short in every
    /// system call, and "." or ".." would make it lead somewhere other than it seems to.
    private static func isPlainPath(_ path: String) -> Bool {
        // Scalars, as in PathUtilities: "/" + a combining mark is a single Character.
        let scalars = path.unicodeScalars
        if scalars.contains("\0") { return false }
        return !scalars.split(separator: "/").contains { component in
            component.elementsEqual(".".unicodeScalars) || component.elementsEqual("..".unicodeScalars)
        }
    }
}
