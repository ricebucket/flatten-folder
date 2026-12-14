import Foundation

/// Moves folders to the Trash.
public protocol Trasher {
    /// Moves the item to the Trash and returns where it ended up, if known.
    func trash(_ url: URL) throws -> URL?
}

/// The real Trash, as Finder uses it (each volume's own Trash for items on other disks).
public struct SystemTrasher: Trasher {
    public init() {}

    public func trash(_ url: URL) throws -> URL? {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }
}

/// Carries out a `FlattenPlan`: moves every planned item into the root, then trashes the folders
/// that are left empty.
public struct FlattenExecutor {
    public var options: FlattenOptions
    public var trasher: any Trasher

    public init(options: FlattenOptions = FlattenOptions(), trasher: any Trasher = SystemTrasher()) {
        self.options = options
        self.trasher = trasher
    }

    /// Never throws: anything that goes wrong is recorded in the report and the item stays put.
    /// If `isCancelled` returns true, moving stops and no folders are trashed.
    public func run(
        _ plan: FlattenPlan,
        progress: ((RunProgress) -> Void)? = nil,
        isCancelled: () -> Bool = { false }
    ) -> FlattenReport {
        let startedAt = Date()
        let root = plan.rootPath
        var moved: [MovedItem] = []
        var problems = plan.problems
        var stoppedEarly = false

        // 1. Move every planned item directly into the root.
        for (index, move) in plan.moves.enumerated() {
            if isCancelled() {
                stoppedEarly = true
                let remaining = plan.moves.count - index
                problems.append(FlattenProblem(
                    path: "",
                    message: localized("Stopped before finishing: \(remaining) items were not moved, and no folders were removed."),
                    stage: .stopped))
                break
            }
            progress?(RunProgress(stage: .moving, completed: index, total: plan.moves.count, currentItem: move.relativePath))

            switch Self.moveIntoRoot(source: root + "/" + move.relativePath, root: root, preferredName: move.name) {
            case .success(let finalName):
                var item = MovedItem(originalPath: move.relativePath, newName: finalName, kind: move.kind)
                if move.hasAppleDoubleCompanion {
                    item.appleDoubleName = moveCompanion(of: move, finalName: finalName, root: root, problems: &problems)
                }
                moved.append(item)
            case .failure(let failure):
                problems.append(FlattenProblem(
                    path: move.relativePath, message: localized("Couldn’t move this item: \(failure.description)."), stage: .move))
            }
        }

        // 2. Trash the folders that are now empty, checking each one again right before it goes.
        var removed: [RemovedFolder] = []
        if !stoppedEarly {
            let finder = EmptyFolderFinder(rootPath: root, rootDevice: plan.rootDevice, options: options)
            let trees = finder.findEmptyTrees()
            for (index, tree) in trees.enumerated() {
                progress?(RunProgress(stage: .removingFolders, completed: index, total: trees.count, currentItem: tree.relativePath))
                switch trash(tree, finder: finder) {
                case .success(let folders): removed += folders
                case .failure(let problem): problems.append(problem)
                }
            }
            problems += finder.leftoverProblems(subfolders: plan.subfolders, removed: Set(removed.map(\.path)))
        }

        return FlattenReport(
            rootPath: root,
            moved: moved,
            removedFolders: removed,
            problems: problems,
            stoppedEarly: stoppedEarly,
            startedAt: startedAt,
            finishedAt: Date())
    }

    /// Trashes one empty folder tree after confirming, from a fresh look at the disk, that it still
    /// holds nothing but folders and metadata.
    func trash(_ tree: EmptyTree, finder: EmptyFolderFinder) -> Result<[RemovedFolder], FlattenProblem> {
        guard let verified = finder.verifyEmptyTree(at: tree.relativePath) else {
            return .failure(FlattenProblem(
                path: tree.relativePath,
                message: localized("Not moved to the Trash: a final check found it is no longer empty."),
                stage: .trash))
        }
        let url = URL(fileURLWithPath: finder.rootPath + "/" + verified.relativePath, isDirectory: true)
        do {
            let trashURL = try trasher.trash(url)
            return .success(verified.directories.map { folder in
                RemovedFolder(
                    path: folder,
                    trashedWith: verified.relativePath,
                    trashURL: folder == verified.relativePath ? trashURL : nil)
            })
        } catch {
            return .failure(FlattenProblem(
                path: tree.relativePath,
                message: localized("Couldn’t move this empty folder to the Trash: \(error.localizedDescription)"),
                stage: .trash))
        }
    }

    /// Moves `source` into `root` under `preferredName`, or the first free "name-2", "name-3", …
    /// Never replaces an existing item. Returns the name used.
    static func moveIntoRoot(source: String, root: String, preferredName: String) -> Result<String, POSIXFailure> {
        var number = 1
        while number <= 100_000 {
            let candidate = number == 1 ? preferredName : CollisionNaming.name(preferredName, number: number)
            switch FileSystemPrimitives.renameWithoutReplacing(from: source, to: root + "/" + candidate) {
            case .moved: return .success(candidate)
            case .destinationExists: number += 1
            case .failed(let failure): return .failure(failure)
            }
        }
        return .failure(POSIXFailure(code: EEXIST))
    }

    /// Keeps a "._name" file paired with its file under the file's new name. On disks without
    /// native extended attributes the kernel has already carried it along; elsewhere we move it.
    /// Returns the companion's new name, or nil if it didn't move.
    private func moveCompanion(
        of move: PlannedMove, finalName: String, root: String, problems: inout [FlattenProblem]
    ) -> String? {
        let companionRel = AppleDouble.companionPath(of: move.relativePath)
        let wantedName = AppleDouble.prefix + finalName
        if FileSystemPrimitives.exists(root + "/" + companionRel) {
            switch Self.moveIntoRoot(source: root + "/" + companionRel, root: root, preferredName: wantedName) {
            case .success(let name):
                return name
            case .failure(let failure):
                problems.append(FlattenProblem(
                    path: companionRel, message: localized("Couldn’t move this “._” metadata file: \(failure.description)."), stage: .move))
                return nil
            }
        }
        return FileSystemPrimitives.exists(root + "/" + wantedName) ? wantedName : nil
    }
}

extension FlattenProblem: Error {}
