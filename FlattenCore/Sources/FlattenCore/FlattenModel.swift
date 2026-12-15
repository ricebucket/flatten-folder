import Foundation

public struct FlattenOptions: Sendable {
    /// Finder's per-folder metadata: view settings, a folder's custom icon, localized folder names.
    public static let finderMetadataNames: Set<String> = [".DS_Store", "Icon\r", ".localized"]

    /// Names that are never moved. They count as disposable folder metadata: a subfolder holding
    /// only these (and empty subfolders) is considered empty and goes to the Trash with them.
    public var metadataNames: Set<String>

    public init(metadataNames: Set<String> = FlattenOptions.finderMetadataNames) {
        self.metadataNames = metadataNames
    }
}

public enum ItemKind: String, Sendable, Hashable {
    /// A regular file.
    case file
    /// A symbolic link, moved as a link (its target is never touched).
    case symlink
    /// A package (app, bundle, .rtfd, …), moved whole.
    case package
    /// A FIFO, socket or device node.
    case other
}

public struct PlannedMove: Sendable, Hashable {
    /// Path relative to the folder being flattened, e.g. "Trip/Day 1/IMG_0001.JPG".
    public let relativePath: String
    public let kind: ItemKind

    public var name: String { PathUtilities.lastComponent(relativePath) }
    public var depth: Int { PathUtilities.depth(relativePath) }

    /// Shallower items first, then Finder order, so the item nearest the top keeps its name.
    static func processingOrder(_ a: PlannedMove, _ b: PlannedMove) -> Bool {
        let (da, db) = (a.depth, b.depth)
        if da != db { return da < db }
        return Ordering.finder(a.relativePath, b.relativePath)
    }
}

/// Everything the scan found; nothing on disk has changed yet.
public struct FlattenPlan: Sendable {
    /// The folder's real path, with any symbolic links on the way resolved.
    public let rootPath: String
    let rootDevice: dev_t
    /// The identity of the folder and of every subfolder the scan opened up (by relative path):
    /// flattening only works in folders that are still these.
    let rootID: FileID
    let folderIDs: [String: FileID]
    /// Items to move into the root, in the order they will be moved.
    public let moves: [PlannedMove]
    /// Every subfolder that will be emptied (relative paths, packages excluded).
    public let subfolders: [String]
    /// Items that will be left alone (unreadable folders, other volumes, …).
    public let problems: [FlattenProblem]

    public var rootName: String { PathUtilities.lastComponent(rootPath) }
    public var hasNothingToDo: Bool { moves.isEmpty && subfolders.isEmpty }

    /// The plans to carry out when several folders are flattened together, in their order. A
    /// folder that flattening another of them empties anyway (one of its subfolders, at any
    /// depth) is left out: choosing A and A/B/C together means flattening A. So is the same
    /// folder chosen twice.
    public static func withoutOverlaps(_ plans: [FlattenPlan]) -> [FlattenPlan] {
        // Paths are compared as UTF-8 bytes, which are exact: Swift's `==` would call "é" and
        // "e" + combining accent equal.
        let roots = plans.map { Array($0.rootPath.utf8) }
        var plansByRoot: [[UInt8]: [Int]] = [:]
        for (index, root) in roots.enumerated() { plansByRoot[root, default: []].append(index) }
        let subfolderSets = plans.map { Set($0.subfolders.map { Array($0.utf8) }) }
        let slash = UInt8(ascii: "/")

        return plans.indices.filter { index in
            let root = roots[index]
            // The same folder chosen twice: the first one stays.
            if plansByRoot[root]?.first != index { return false }
            // Inside another chosen folder that empties it: try each folder above this one.
            var cut = root.lastIndex(of: slash)
            while let end = cut, end > 0 {
                let relativePath = Array(root[(end + 1)...])
                if let outers = plansByRoot[Array(root[..<end])],
                   outers.contains(where: { subfolderSets[$0].contains(relativePath) }) {
                    return false
                }
                cut = root[..<end].lastIndex(of: slash)
            }
            return true
        }.map { plans[$0] }
    }
}

public struct MovedItem: Sendable, Hashable {
    /// Where it was, relative to the flattened folder.
    public let originalPath: String
    /// Its name now, directly inside the flattened folder.
    public let newName: String
    public let kind: ItemKind
    /// The new name of the item's "._" file (its extended attributes on exFAT/FAT disks), which
    /// moved with it. macOS writes one for nearly every file on such disks, so these aren't
    /// listed as items of their own.
    public var appleDoubleName: String? = nil

    public var originalName: String { PathUtilities.lastComponent(originalPath) }
    /// Compares the exact characters: Swift's `==` would call "é" and "e" + combining accent equal.
    public var wasRenamed: Bool { !newName.unicodeScalars.elementsEqual(originalName.unicodeScalars) }
}

public struct RemovedFolder: Sendable, Hashable {
    /// The folder, relative to the flattened folder.
    public let path: String
    /// The outermost empty folder that went to the Trash, carrying this one inside it.
    public let trashedWith: String
    /// Where the outermost folder ended up in the Trash (only set on that folder's own entry).
    public let trashURL: URL?
}

public struct FlattenProblem: Sendable, Hashable {
    public enum Stage: String, Sendable {
        case scan, move, trash, leftover, stopped
    }

    /// Relative path of the item concerned; empty for the folder as a whole.
    public let path: String
    public let message: String
    public let stage: Stage
}

public struct FlattenReport: Sendable {
    public let rootPath: String
    public let moved: [MovedItem]
    public let removedFolders: [RemovedFolder]
    public let problems: [FlattenProblem]
    /// The user stopped it before every item was moved; no folders were removed.
    public let stoppedEarly: Bool
    public let startedAt: Date
    public let finishedAt: Date

    public var rootName: String { PathUtilities.lastComponent(rootPath) }
    public var renamedCount: Int { moved.reduce(0) { $1.wasRenamed ? $0 + 1 : $0 } }

    /// A folder chosen along with others whose turn never came, because the user clicked Stop
    /// first: nothing in it was touched.
    public static func notStarted(rootPath: String, at date: Date = Date()) -> FlattenReport {
        FlattenReport(
            rootPath: rootPath, moved: [], removedFolders: [],
            problems: [FlattenProblem(
                path: "", message: localized("Stopped before starting: nothing was moved, and no folders were removed."),
                stage: .stopped)],
            stoppedEarly: true, startedAt: date, finishedAt: date)
    }
}

public struct ScanProgress: Sendable {
    public let foldersScanned: Int
    public let itemsFound: Int
    public let currentFolder: String
}

public struct RunProgress: Sendable {
    public enum Stage: Sendable { case moving, removingFolders }
    public let stage: Stage
    public let completed: Int
    public let total: Int
    public let currentItem: String
}

public enum FlattenError: Error, LocalizedError, Equatable {
    case cannotRead(path: String, reason: String)
    case notAFolder(path: String)

    public var errorDescription: String? {
        switch self {
        case .cannotRead(let path, let reason): return localized("Couldn’t read \(ReportQuoting.inline(path)): \(reason).")
        case .notAFolder(let path): return localized("\(ReportQuoting.inline(path)) isn’t a folder.")
        }
    }
}
