import Darwin

/// Why a folder under the root couldn't be reached through handles.
enum FolderAccessFailure: Error {
    /// The folder at this relative path is gone or can't be opened (permissions, I/O, …).
    case cannotOpen(folder: String, POSIXFailure)
    /// The folder at this relative path isn't the one recorded any more: it was replaced, moved
    /// away, or turned into a link.
    case replaced(folder: String)

    var folder: String {
        switch self {
        case .cannotOpen(let folder, _), .replaced(let folder): return folder
        }
    }
}

/// Open handles on one folder under the root and on every folder between the two. Each is opened
/// by name inside the one above it, never through a link, and must be the folder recorded for its
/// path (same device and inode), so nothing can lead the work outside the root.
///
/// Going to another folder keeps the handles the two share and closes the rest, so at most one
/// handle per level of depth is open at a time, however many folders there are.
final class FolderChain {
    private let root: Int32
    private var names: [String] = []
    private var handles: [Int32] = []

    /// `root` stays the caller's to close.
    init(root: Int32) {
        self.root = root
    }

    deinit { closeAll() }

    func closeAll() {
        for fd in handles.reversed() { close(fd) }
        handles = []
        names = []
    }

    /// A handle on the folder at `relativePath` ("" for the root), valid until the next call.
    /// `expected` gives the identity each folder on the way must have.
    func handle(for relativePath: String, expected: [String: FileID]) -> Result<Int32, FolderAccessFailure> {
        let target = PathUtilities.components(relativePath)
        var shared = 0
        while shared < names.count, shared < target.count, names[shared].utf8.elementsEqual(target[shared].utf8) {
            shared += 1
        }
        while handles.count > shared {
            close(handles.removeLast())
            names.removeLast()
        }
        var path = names.joined(separator: "/")
        for name in target[shared...] {
            path = path.isEmpty ? name : path + "/" + name
            let fd: Int32
            switch FileSystemPrimitives.openFolder(name, in: handles.last ?? root) {
            case .success(let opened):
                fd = opened
            case .failure(let failure) where failure.code == ELOOP || failure.code == ENOTDIR:
                return .failure(.replaced(folder: path))
            case .failure(let failure):
                return .failure(.cannotOpen(folder: path, failure))
            }
            guard case .success(let st) = FileSystemPrimitives.fstatEntry(fd), let id = expected[path], st.id == id else {
                close(fd)
                return .failure(.replaced(folder: path))
            }
            handles.append(fd)
            names.append(name)
        }
        return .success(handles.last ?? root)
    }
}
