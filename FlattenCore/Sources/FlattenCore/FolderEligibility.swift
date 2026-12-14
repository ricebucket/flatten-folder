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
            return protectedLocationReason(path, home: home).map { .ineligible(reason: $0) } ?? .eligible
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
        let parent = (path as NSString).deletingLastPathComponent
        if case .success(let parentStat) = FileSystemPrimitives.lstatEntry(parent), parentStat.device != st.device {
            return .ineligible(reason: localized("It’s the top level of a disk or volume."))
        }
        let resolved = FileSystemPrimitives.realPath(path) ?? path
        return protectedLocationReason(resolved, home: home).map { .ineligible(reason: $0) } ?? .eligible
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

        let accountFolders: Set<String> = [
            home + "/Library",
            home + "/Library/Mobile Documents",
            home + "/Library/Mobile Documents/com~apple~CloudDocs",
            home + "/Library/CloudStorage",
        ]
        if accountFolders.contains(path) { return localized("It’s a folder macOS manages for your account.") }
        if (path as NSString).deletingLastPathComponent == home + "/Library/CloudStorage" {
            return localized("It’s the top level of a cloud storage drive.")
        }
        if path == home + "/.Trash" || path.hasPrefix(home + "/.Trash/") { return localized("It’s in the Trash.") }
        return nil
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
