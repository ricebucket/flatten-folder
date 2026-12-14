import Darwin
import Foundation

/// What `lstat` says an entry is. Symbolic links are never followed.
enum EntryType: Sendable {
    case regular, directory, symlink, other
}

struct EntryStat: Sendable {
    let type: EntryType
    let device: dev_t
}

/// A failed system call, described the way the system describes it ("Operation not permitted").
public struct POSIXFailure: Error, CustomStringConvertible, Sendable, Equatable {
    public let code: Int32

    /// The system's description, in the app's language for the failures that moving files can
    /// run into (the system only describes them in English).
    public var description: String {
        switch code {
        case EPERM: return localized("Operation not permitted")
        case ENOENT: return localized("No such file or directory")
        case EIO: return localized("Input/output error")
        case ENXIO: return localized("Device not configured")
        case EACCES: return localized("Permission denied")
        case EBUSY: return localized("Resource busy")
        case EEXIST: return localized("File exists")
        case EXDEV: return localized("Cross-device link")
        case ENOTDIR: return localized("Not a directory")
        case EISDIR: return localized("Is a directory")
        case EINVAL: return localized("Invalid argument")
        case ENOSPC: return localized("No space left on device")
        case EROFS: return localized("Read-only file system")
        case EAGAIN: return localized("Resource temporarily unavailable")
        case ENOTSUP: return localized("Operation not supported")
        case ETIMEDOUT: return localized("Operation timed out")
        case ELOOP: return localized("Too many levels of symbolic links")
        case ENAMETOOLONG: return localized("File name too long")
        case ENOTEMPTY: return localized("Directory not empty")
        case EDQUOT: return localized("Disc quota exceeded")
        case ESTALE: return localized("Stale NFS file handle")
        case EILSEQ: return localized("Illegal byte sequence")
        default: return String(cString: strerror(code))
        }
    }

    static var current: POSIXFailure { POSIXFailure(code: errno) }
}

/// Thin wrappers around the system calls the engine relies on.
///
/// Paths are plain Swift strings whose UTF-8 bytes go to the kernel unchanged, and names come
/// straight from `readdir`, so every name round-trips exactly as it is stored on disk.
enum FileSystemPrimitives {
    static func lstatEntry(_ path: String) -> Result<EntryStat, POSIXFailure> {
        var st = stat()
        guard lstat(path, &st) == 0 else { return .failure(.current) }
        let type: EntryType
        switch st.st_mode & S_IFMT {
        case S_IFREG: type = .regular
        case S_IFDIR: type = .directory
        case S_IFLNK: type = .symlink
        default: type = .other
        }
        return .success(EntryStat(type: type, device: st.st_dev))
    }

    /// True if anything (including a dangling symlink) exists at `path`.
    static func exists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    /// Every name in the directory except `.` and `..`, hidden ones included.
    static func listDirectory(_ path: String) -> Result<[String], POSIXFailure> {
        guard let dir = opendir(path) else { return .failure(.current) }
        defer { closedir(dir) }
        var names: [String] = []
        errno = 0
        while let entry = readdir(dir) {
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(length), as: UTF8.self)
            }
            if name != "." && name != ".." {
                names.append(name)
            }
            errno = 0
        }
        if errno != 0 { return .failure(.current) }
        return .success(names)
    }

    enum RenameOutcome: Equatable {
        case moved
        case destinationExists
        case failed(POSIXFailure)
    }

    /// Renames without ever replacing an existing item. Uses the kernel's atomic `RENAME_EXCL`; on
    /// volumes that don't support it, falls back to checking first.
    static func renameWithoutReplacing(from source: String, to destination: String) -> RenameOutcome {
        if renamex_np(source, destination, UInt32(RENAME_EXCL)) == 0 { return .moved }
        let failure = POSIXFailure.current
        switch failure.code {
        case EEXIST:
            return .destinationExists
        case ENOTSUP:
            if exists(destination) { return .destinationExists }
            if rename(source, destination) == 0 { return .moved }
            return .failed(.current)
        default:
            return .failed(failure)
        }
    }

    /// True for directories Finder presents as a single file: apps, bundles, `.rtfd`, libraries, …
    static func isPackage(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        return (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
    }

    /// The path with symlinks in it resolved, or nil if it can't be resolved.
    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

enum PathUtilities {
    /// The file-system path of a file URL, without a trailing slash (except for "/").
    static func cleanPath(_ url: URL) -> String {
        var path = url.path(percentEncoded: false)
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    // These split on Unicode scalars, not Characters: a name may begin with a combining mark,
    // and Swift joins "/" + that mark into one Character, which hides the slash.

    static func lastComponent(_ relativePath: String) -> String {
        let scalars = relativePath.unicodeScalars
        guard let slash = scalars.lastIndex(of: "/") else { return relativePath }
        return String(scalars[scalars.index(after: slash)...])
    }

    static func parent(_ relativePath: String) -> String {
        let scalars = relativePath.unicodeScalars
        guard let slash = scalars.lastIndex(of: "/") else { return "" }
        return String(scalars[..<slash])
    }

    static func depth(_ relativePath: String) -> Int {
        relativePath.unicodeScalars.reduce(0) { $1 == "/" ? $0 + 1 : $0 }
    }
}

enum Ordering {
    /// Finder's order ("file 2" before "file 10"), with a byte-wise tie-break so the order is total.
    static func finder(_ a: String, _ b: String) -> Bool {
        switch a.localizedStandardCompare(b) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return a < b
        }
    }
}

/// AppleDouble files ("._name") hold the extended attributes of "name" on disks that can't store
/// them natively (exFAT/FAT camera cards, some network shares).
enum AppleDouble {
    static let prefix = "._"

    /// "photo.jpg" for "._photo.jpg"; nil if `name` isn't an AppleDouble name.
    static func companionName(of name: String) -> String? {
        // Unicode scalars, as in PathUtilities: "_" + a combining mark is a single Character.
        let scalars = name.unicodeScalars
        let prefixLength = prefix.unicodeScalars.count
        guard scalars.starts(with: prefix.unicodeScalars), scalars.count > prefixLength else { return nil }
        return String(scalars.dropFirst(prefixLength))
    }

    /// "a/._photo.jpg" for "a/photo.jpg": where the item's "._" file sits.
    static func companionPath(of relativePath: String) -> String {
        let parent = PathUtilities.parent(relativePath)
        let name = prefix + PathUtilities.lastComponent(relativePath)
        return parent.isEmpty ? name : parent + "/" + name
    }
}
