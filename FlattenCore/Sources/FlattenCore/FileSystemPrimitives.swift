import Darwin
import Foundation

/// What `lstat` says an entry is. Symbolic links are never followed.
enum EntryType: Sendable {
    case regular, directory, symlink, other
}

/// An item's identity on its disk: while it exists, no other item has the same device and inode,
/// whatever its name or path.
struct FileID: Hashable, Sendable {
    let device: dev_t
    let inode: ino_t
}

struct EntryStat: Sendable {
    let type: EntryType
    let device: dev_t
    let inode: ino_t

    var id: FileID { FileID(device: device, inode: inode) }

    init(_ st: stat) {
        switch st.st_mode & S_IFMT {
        case S_IFREG: type = .regular
        case S_IFDIR: type = .directory
        case S_IFLNK: type = .symlink
        default: type = .other
        }
        device = st.st_dev
        inode = st.st_ino
    }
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
/// Paths and names are plain Swift strings whose UTF-8 bytes go to the kernel unchanged, and names
/// come straight from `readdir`, so every name round-trips exactly as it is stored on disk.
///
/// Flattening works through open folder handles, one name at a time (`openat`, `renameatx_np`,
/// …), so no symbolic link is ever followed below the folder being flattened, and a folder that is
/// swapped for another, or for a link, is noticed instead of used. The functions that take a path
/// are for judging a folder before it is flattened.
enum FileSystemPrimitives {
    // MARK: - By path

    static func lstatEntry(_ path: String) -> Result<EntryStat, POSIXFailure> {
        var st = stat()
        guard lstat(path, &st) == 0 else { return .failure(.current) }
        return .success(EntryStat(st))
    }

    /// True if anything (including a dangling symlink) exists at `path`.
    static func exists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    /// Every name in the directory except `.` and `..`, hidden ones included.
    static func listDirectory(_ path: String) -> Result<[String], POSIXFailure> {
        guard let dir = opendir(path) else { return .failure(.current) }
        return readNames(dir)
    }

    // MARK: - Through folder handles

    /// Opens the folder to flatten. Its path must not go through any symbolic link.
    static func openRoot(_ path: String) -> Result<Int32, POSIXFailure> {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        return fd >= 0 ? .success(fd) : .failure(.current)
    }

    /// Opens the folder called `name` inside the open folder `parent`. Fails with ELOOP if it's a
    /// symbolic link, and ENOTDIR if it isn't a folder.
    static func openFolder(_ name: String, in parent: Int32) -> Result<Int32, POSIXFailure> {
        guard isSingleName(name) else { return .failure(POSIXFailure(code: EINVAL)) }
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        return fd >= 0 ? .success(fd) : .failure(.current)
    }

    /// What the open handle `fd` refers to.
    static func fstatEntry(_ fd: Int32) -> Result<EntryStat, POSIXFailure> {
        var st = stat()
        guard fstat(fd, &st) == 0 else { return .failure(.current) }
        return .success(EntryStat(st))
    }

    /// The entry called `name` in the open folder `folder`, without following it if it's a link.
    static func lstatEntry(_ name: String, in folder: Int32) -> Result<EntryStat, POSIXFailure> {
        guard isSingleName(name) else { return .failure(POSIXFailure(code: EINVAL)) }
        var st = stat()
        guard fstatat(folder, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return .failure(.current) }
        return .success(EntryStat(st))
    }

    static func exists(_ name: String, in folder: Int32) -> Bool {
        if case .success = lstatEntry(name, in: folder) { return true }
        return false
    }

    static func isRegularFile(_ name: String, in folder: Int32) -> Bool {
        if case .success(let st) = lstatEntry(name, in: folder) { return st.type == .regular }
        return false
    }

    /// Every name in the open folder except `.` and `..`, hidden ones included.
    static func listDirectory(_ folder: Int32) -> Result<[String], POSIXFailure> {
        // fdopendir takes over the handle it's given, so it gets a copy, read from the start.
        let copy = dup(folder)
        guard copy >= 0 else { return .failure(.current) }
        guard let dir = fdopendir(copy) else {
            let failure = POSIXFailure.current
            close(copy)
            return .failure(failure)
        }
        rewinddir(dir)
        return readNames(dir)
    }

    /// The path the system has for the open item now, with no symbolic link in it; nil if it's
    /// longer than the system allows for a path.
    static func path(of fd: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) != -1 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// True for disks that keep extended attributes in "._" files beside each item (exFAT, FAT),
    /// where macOS creates, moves and copies those files itself.
    static func keepsMetadataInDotUnderscoreFiles(_ fd: Int32) -> Bool {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.volattr = attrgroup_t(UInt32(ATTR_VOL_INFO) | UInt32(ATTR_VOL_CAPABILITIES))
        struct Reply {
            var length: UInt32 = 0
            var capabilities = vol_capabilities_attr_t()
        }
        var reply = Reply()
        let nativeAttributes = UInt32(VOL_CAP_INT_EXTENDED_ATTR)
        guard fgetattrlist(fd, &request, &reply, MemoryLayout<Reply>.size, 0) == 0,
              reply.capabilities.valid.1 & nativeAttributes != 0 else { return false }
        return reply.capabilities.capabilities.1 & nativeAttributes == 0
    }

    /// Folder handles stay open one per level of the folder being worked on: lift the usual limit
    /// of 256 open files, so very deep folders don't run out.
    static func allowManyOpenFolders() {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return }
        let wanted = min(limit.rlim_max, 10_240)  // OPEN_MAX
        if limit.rlim_cur < wanted {
            limit.rlim_cur = wanted
            setrlimit(RLIMIT_NOFILE, &limit)
        }
    }

    /// One name, never a path: the handle-based calls must not be led through other folders.
    private static func isSingleName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.utf8.contains(UInt8(ascii: "/"))
    }

    private static func readNames(_ dir: UnsafeMutablePointer<DIR>) -> Result<[String], POSIXFailure> {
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

    /// Moves `name` in the open folder `source` to `newName` in the open folder `destination`,
    /// never replacing an existing item. Uses the kernel's atomic `RENAME_EXCL`; on disks that don't
    /// support it, reserves the name first (`renameOntoReservedName`).
    static func renameWithoutReplacing(
        _ name: String, in source: Int32, to newName: String, in destination: Int32
    ) -> RenameOutcome {
        guard isSingleName(name), isSingleName(newName) else { return .failed(POSIXFailure(code: EINVAL)) }
        let outcome = renameOnce(name, in: source, to: newName, in: destination)
        // FAT32 lists a name that was written precomposed (as Windows writes "é") in decomposed form,
        // and then can't rename it by that spelling, only by the precomposed one; exFAT does the same
        // with "._" files. Both spellings name the same item there.
        if case .failed(let failure) = outcome, failure.code == ENOENT, exists(name, in: source) {
            let precomposed = name.precomposedStringWithCanonicalMapping
            if !precomposed.utf8.elementsEqual(name.utf8) {
                return renameOnce(precomposed, in: source, to: newName, in: destination)
            }
        }
        return outcome
    }

    private static func renameOnce(
        _ name: String, in source: Int32, to newName: String, in destination: Int32
    ) -> RenameOutcome {
        if renameatx_np(source, name, destination, newName, UInt32(RENAME_EXCL)) == 0 { return .moved }
        let failure = POSIXFailure.current
        switch failure.code {
        case EEXIST: return .destinationExists
        case ENOTSUP: return renameOntoReservedName(name, in: source, to: newName, in: destination)
        default: return .failed(failure)
        }
    }

    /// For disks without the kernel's "never replace" rename (exFAT, FAT, some network shares):
    /// claims the name first with an empty placeholder, which can only be created while nothing
    /// has that name, then moves the item onto it, which replaces only the placeholder. Nothing
    /// can take the name in between.
    static func renameOntoReservedName(
        _ name: String, in source: Int32, to newName: String, in destination: Int32
    ) -> RenameOutcome {
        let item: EntryStat
        switch lstatEntry(name, in: source) {
        case .success(let found): item = found
        case .failure(let failure): return .failed(failure)
        }
        // Only a folder can take the place of a folder, and only a non-folder that of a non-folder.
        let isFolder = item.type == .directory
        if isFolder {
            guard mkdirat(destination, newName, 0o700) == 0 else { return reservationFailed() }
        } else {
            let fd = openat(destination, newName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { return reservationFailed() }
            close(fd)
        }
        let placeholder = lstatEntry(newName, in: destination)
        if renameat(source, name, destination, newName) == 0 { return .moved }
        let failure = POSIXFailure.current
        // Take the placeholder away again, if it's still the one made here.
        if case .success(let made) = placeholder, case .success(let now) = lstatEntry(newName, in: destination),
           now.id == made.id {
            unlinkat(destination, newName, isFolder ? AT_REMOVEDIR : 0)
        }
        return .failed(failure)
    }

    private static func reservationFailed() -> RenameOutcome {
        let failure = POSIXFailure.current
        return failure.code == EEXIST ? .destinationExists : .failed(failure)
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
    /// "a/b/c" → ["a", "b", "c"]; "" → [].
    static func components(_ relativePath: String) -> [String] {
        // Scalars, as below.
        relativePath.unicodeScalars.split(separator: "/").map { String(Substring($0)) }
    }

    /// True if `relativePath` is one of `folders` or inside one of them.
    static func isInside(_ relativePath: String, anyOf folders: Set<String>) -> Bool {
        guard !folders.isEmpty else { return false }
        var prefix = ""
        for component in components(relativePath) {
            prefix = prefix.isEmpty ? component : prefix + "/" + component
            if folders.contains(prefix) { return true }
        }
        return false
    }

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

    /// "._photo.jpg" for "photo.jpg", and "photo.jpg" for "._photo.jpg": the other name of the pair.
    static func partnerName(of name: String) -> String {
        companionName(of: name) ?? prefix + name
    }

    /// "a/._photo.jpg" for "a/photo.jpg": where the item's "._" file sits.
    static func companionPath(of relativePath: String) -> String {
        let parent = PathUtilities.parent(relativePath)
        let name = prefix + PathUtilities.lastComponent(relativePath)
        return parent.isEmpty ? name : parent + "/" + name
    }
}
