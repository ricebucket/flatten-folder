import Foundation

/// Names for a moved item whose name is already taken in the destination folder:
/// "photo.jpg" → "photo-2.jpg", "photo-3.jpg", …
public enum CollisionNaming {
    /// Longest file name, in UTF-8 bytes, that every macOS file system accepts.
    public static let maxNameLength = 255

    /// The name to try on attempt `number` (2, 3, …).
    ///
    ///     "photo.jpg"      → "photo-2.jpg"
    ///     "archive.tar.gz" → "archive-2.tar.gz"
    ///     "README"         → "README-2"
    ///     ".env"           → ".env-2"
    ///     "v1.2 notes"     → "v1.2 notes-2"   (" notes" isn't an extension)
    ///
    /// If the result would be too long, the part before the extension is shortened.
    public static func name(_ original: String, number: Int, maxLength: Int = maxNameLength) -> String {
        precondition(number >= 2, "collision numbers start at 2")
        let (stem, ext) = splitExtension(original)
        let suffix = "-\(number)"
        var base = stem
        while !base.isEmpty && base.utf8.count + suffix.utf8.count + ext.utf8.count > maxLength {
            base.removeLast()
        }
        return base + suffix + ext
    }

    /// Splits a name into the part to number and its extension (with the dot), e.g.
    /// ("archive", ".tar.gz"). Names with no plausible extension get ("name", "").
    public static func splitExtension(_ name: String) -> (stem: String, ext: String) {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        let ext = name[name.index(after: dot)...]
        var stem = name[..<dot]
        guard isPlausibleExtension(ext), !stem.allSatisfy({ $0 == "." }) else { return (name, "") }

        var fullExtension = "." + ext
        // Keep compound archive extensions together: "archive-2.tar.gz", not "archive.tar-2.gz".
        if let innerDot = stem.lastIndex(of: "."), innerDot != stem.startIndex,
           stem[stem.index(after: innerDot)...].lowercased() == "tar" {
            fullExtension = String(stem[innerDot...]) + fullExtension
            stem = stem[..<innerDot]
        }
        return (String(stem), fullExtension)
    }

    /// Up to 15 ASCII letters/digits (at least one letter), so "v1.2" or "notes. final" don't count.
    private static func isPlausibleExtension(_ ext: Substring) -> Bool {
        !ext.isEmpty && ext.count <= 15
            && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
            && ext.contains { $0.isLetter }
    }
}
