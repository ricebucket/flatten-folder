import Darwin
import Foundation
import UniformTypeIdentifiers

/// Decides whether a folder may be flattened at all. Refuses anything that isn't a plain folder
/// (files, packages, links) and places where flattening would wreck the system or the account.
public enum FolderEligibility {
    public enum Verdict: Equatable, Sendable {
        case eligible
        /// Why, as a sentence in the app's language.
        case ineligible(reason: String)
    }

    /// - Parameter lenient: For the Finder extension, which may be unable to read metadata inside
    ///   privacy-protected folders. When it can't tell, it trusts the URL and lets the app decide.
    public static func check(_ url: URL, lenient: Bool = false, homeDirectory: String? = nil) -> Verdict {
        guard url.isFileURL else { return .ineligible(reason: localized("It isn’t a file on this Mac.")) }
        let path = PathUtilities.cleanPath(url)
        let home = homeDirectory ?? realHomeDirectory()
        if path == "/" { return .ineligible(reason: localized("It’s the top level of the startup disk.")) }

        let st: EntryStat
        switch FileSystemPrimitives.lstatEntry(path) {
        case .success(let found):
            st = found
        case .failure(let failure) where lenient && (failure.code == EPERM || failure.code == EACCES):
            guard url.hasDirectoryPath else { return .ineligible(reason: localized("It isn’t a folder.")) }
            if isPackageExtension(url.pathExtension) {
                return .ineligible(reason: localized("It’s a package, which Finder shows as a file."))
            }
            return reason(for: path, home: home).map { .ineligible(reason: $0) } ?? .eligible
        case .failure(let failure):
            return .ineligible(reason: localized("It can’t be read (\(failure.description))."))
        }

        switch st.type {
        case .symlink: return .ineligible(reason: localized("It’s a symbolic link, not a folder."))
        case .directory: break
        default: return .ineligible(reason: localized("It isn’t a folder."))
        }
        if FileSystemPrimitives.isPackage(path) {
            return .ineligible(reason: localized("It’s a package (like an app), which Finder shows as a file."))
        }
        // Judge the folder the path really leads to: "/Users/.." is the startup disk, and
        // "/Volumes/Card/DCIM/.." is the top level of Card.
        let resolved = FileSystemPrimitives.realPath(path) ?? path
        if resolved == "/" { return .ineligible(reason: localized("It’s the top level of the startup disk.")) }
        let parent = (resolved as NSString).deletingLastPathComponent
        if case .success(let parentStat) = FileSystemPrimitives.lstatEntry(parent), parentStat.device != st.device {
            return .ineligible(reason: localized("It’s the top level of a disk or volume."))
        }
        return reason(for: resolved, home: home).map { .ineligible(reason: $0) } ?? .eligible
    }

    private static func reason(for path: String, home: String) -> String? {
        if let reason = protectedLocationReason(path, home: home) { return reason }
        if isInsidePackage(path) {
            return localized("It’s inside a package (like an app), which Finder shows as a file.")
        }
        return nil
    }

    /// True if a folder above `path` is a package: what's inside belongs to the app or document.
    static func isInsidePackage(_ path: String) -> Bool {
        var ancestor = ""
        for component in PathUtilities.components(path).dropLast() {
            ancestor += "/" + component
            if isPackageExtension((component as NSString).pathExtension) || FileSystemPrimitives.isPackage(ancestor) {
                return true
            }
        }
        return false
    }

    public static func isEligible(_ url: URL, lenient: Bool = false) -> Bool {
        check(url, lenient: lenient) == .eligible
    }

    /// Why `path` (already resolved) is off limits, or nil if it isn't.
    static func protectedLocationReason(_ path: String, home: String) -> String? {
        if path == home { return localized("It’s your home folder.") }
        if home.hasPrefix(path + "/") { return localized("It contains your home folder.") }

        let systemFolders: Set<String> = [
            "/Applications", "/Library", "/System", "/Users", "/Volumes", "/Network", "/cores", "/dev",
            "/private", "/private/etc", "/private/tmp", "/private/var", "/etc", "/tmp", "/var",
            "/usr", "/bin", "/sbin", "/opt", "/System/Volumes/Data",
        ]
        if systemFolders.contains(path) { return localized("It’s a system folder.") }
        for prefix in ["/System/", "/Library/", "/usr/", "/bin/", "/sbin/", "/private/etc/", "/private/var/db/"]
        where path.hasPrefix(prefix) {
            return localized("It’s inside a system folder.")
        }

        // Apps, and everything inside their folders, belong to their installers.
        if path == home + "/Applications" { return localized("It’s an Applications folder.") }
        if path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/") {
            return localized("It’s inside an Applications folder.")
        }

        // The Trash in the home folder, and each disk's own (".Trashes" at its top level).
        if path == home + "/.Trash" || path.hasPrefix(home + "/.Trash/")
            || path.hasSuffix("/.Trashes") || path.contains("/.Trashes/") {
            return localized("It’s in the Trash.")
        }

        let library = home + "/Library"
        if path == library || path.hasPrefix(library + "/") {
            return libraryReason(PathUtilities.components(String(path.dropFirst(library.count))))
        }

        // The folders near the top of the startup disk hold everything else: Documents, Downloads,
        // Shared, … Other disks are refused only at their own top level.
        if !path.hasPrefix("/Volumes/"), PathUtilities.components(path).count <= 3 {
            return localized("It’s too near the top of the startup disk.")
        }
        return nil
    }

    /// Inside the Library folder of the home folder (`within` is the path below it), only folders in
    /// iCloud Drive and in cloud storage drives may be flattened, and not their top levels.
    private static func libraryReason(_ within: [String]) -> String? {
        let managed = localized("It’s a folder macOS manages for your account.")
        let driveTop = localized("It’s the top level of a cloud storage drive.")
        guard let first = within.first else { return managed }  // Library itself
        switch first {
        case "CloudStorage":  // CloudStorage/<drive>/…
            return within.count == 1 ? managed : within.count == 2 ? driveTop : nil
        case "Mobile Documents":
            guard within.count >= 3 else { return managed }
            if within[1] == "com~apple~CloudDocs" {
                // iCloud Drive. Its Desktop and Documents are those of the home folder, when they are
                // kept in iCloud.
                return within.count == 3 && (within[2] == "Desktop" || within[2] == "Documents") ? managed : nil
            }
            // An app's iCloud folder: what Finder shows of it is its Documents folder.
            guard within[2] == "Documents" else { return managed }
            return within.count == 3 ? driveTop : nil
        default:
            return localized("It’s inside your Library folder, where apps keep their data.")
        }
    }

    /// True if the system declares the extension as a package type ("app", "rtfd", "photoslibrary", …).
    static func isPackageExtension(_ ext: String) -> Bool {
        // Without `conformingTo: .directory` the lookup only considers data types and misses packages;
        // an undeclared extension yields a dynamic type, which must not count.
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext, conformingTo: .directory), !type.isDynamic
        else { return false }
        return type.conforms(to: .package)
    }

    /// The account's real home folder, even inside a sandbox (where NSHomeDirectory() is the container).
    static func realHomeDirectory() -> String {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            let home = String(cString: dir)
            return FileSystemPrimitives.realPath(home) ?? home
        }
        return NSHomeDirectory()
    }
}
