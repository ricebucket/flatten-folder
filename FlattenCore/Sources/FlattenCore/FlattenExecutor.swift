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
///
/// It works through folder handles (see `FolderChain`): every folder is reached by name from the
/// root, never through a link, and must still be the folder the scan saw. A folder that was
/// replaced, or turned into a link, after the scan is left alone.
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
        var moved: [MovedItem] = []
        var removed: [RemovedFolder] = []
        var problems = plan.problems
        var stoppedEarly = false
        func report() -> FlattenReport {
            FlattenReport(
                rootPath: plan.rootPath, moved: moved, removedFolders: removed, problems: problems,
                stoppedEarly: stoppedEarly, startedAt: startedAt, finishedAt: Date())
        }
        FileSystemPrimitives.allowManyOpenFolders()

        // Open the folder again, never through a link, and make sure it's the one that was scanned.
        let root: Int32
        let movedOrReplaced = FlattenProblem(
            path: "", message: localized("Nothing was moved: the folder was moved or replaced after the scan."), stage: .move)
        switch FileSystemPrimitives.openRoot(plan.rootPath) {
        case .success(let fd):
            guard case .success(let st) = FileSystemPrimitives.fstatEntry(fd), st.id == plan.rootID else {
                close(fd)
                problems.append(movedOrReplaced)
                return report()
            }
            root = fd
        case .failure(let failure) where [ENOENT, ENOTDIR, ELOOP].contains(failure.code):
            problems.append(movedOrReplaced)
            return report()
        case .failure(let failure):
            problems.append(FlattenProblem(
                path: "", message: localized("Nothing was moved: the folder couldn’t be opened again (\(failure.description))."), stage: .move))
            return report()
        }
        defer { close(root) }

        // 1. Move every planned item directly into the root.
        var nextNumbers = NextNumbers()
        var leftAlone: Set<String> = []  // folders that changed after the scan
        var strandedMetadata: Set<String> = []  // "._" files whose file moved without them
        let chain = FolderChain(root: root)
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

            let folderRel = PathUtilities.parent(move.relativePath)
            if PathUtilities.isInside(folderRel, anyOf: leftAlone) { continue }
            let folder: Int32
            switch chain.handle(for: folderRel, expected: plan.folderIDs) {
            case .success(let fd):
                folder = fd
            case .failure(let failure):
                leftAlone.insert(failure.folder)
                switch failure {
                case .replaced(let changed):
                    problems.append(FlattenProblem(
                        path: changed,
                        message: localized("Left alone: it was replaced, or turned into a link, after the scan, so nothing in it was moved."),
                        stage: .move))
                case .cannotOpen(let changed, let error):
                    problems.append(FlattenProblem(
                        path: changed,
                        message: localized("Couldn’t open this folder again (\(error.description)), so nothing in it was moved."),
                        stage: .move))
                }
                continue
            }

            // An item and its "._" metadata file go together, or not at all.
            let companion = AppleDouble.prefix + move.name
            let hasCompanion = FileSystemPrimitives.isRegularFile(companion, in: folder)
            let numberBefore = nextNumbers[move.name]
            let finalName: String
            switch Self.moveIntoRoot(move.name, from: folder, root: root, nextNumbers: &nextNumbers) {
            case .success(let name):
                finalName = name
            case .failure(let failure):
                problems.append(FlattenProblem(
                    path: move.relativePath, message: localized("Couldn’t move this item: \(failure.description)."), stage: .move))
                continue
            }
            var item = MovedItem(originalPath: move.relativePath, newName: finalName, kind: move.kind)
            if hasCompanion {
                switch Self.moveCompanion(companion, from: folder, finalName: finalName, root: root) {
                case .success(let name):
                    item.appleDoubleName = name
                case .failure(let failure):
                    // Put the item back rather than separate it from its metadata.
                    if FileSystemPrimitives.renameWithoutReplacing(finalName, in: root, to: move.name, in: folder) == .moved {
                        nextNumbers[move.name] = numberBefore  // its name is free again
                        problems.append(FlattenProblem(
                            path: move.relativePath,
                            message: localized("Not moved: its “._” metadata file couldn’t move with it (\(failure.description))."),
                            stage: .move))
                        continue
                    }
                    let companionRel = AppleDouble.companionPath(of: move.relativePath)
                    strandedMetadata.insert(companionRel)
                    problems.append(FlattenProblem(
                        path: companionRel,
                        message: localized("Couldn’t move this “._” metadata file with its file (\(failure.description)); it stays, and so does its folder."),
                        stage: .move))
                }
            }
            moved.append(item)
        }
        chain.closeAll()

        // 2. Trash the folders that are now empty, checking each one again right before it goes.
        if !stoppedEarly {
            // Report the new stage before the search, which can take a while in a big folder:
            // from here on there is nothing left to stop.
            progress?(RunProgress(stage: .removingFolders, completed: 0, total: 0, currentItem: ""))
            let finder = EmptyFolderFinder(
                rootPath: plan.rootPath, root: root, rootDevice: plan.rootDevice, options: options, keep: strandedMetadata)
            let found = finder.findEmptyTrees()
            let trashChain = FolderChain(root: root)
            for (index, tree) in found.trees.enumerated() {
                progress?(RunProgress(stage: .removingFolders, completed: index, total: found.trees.count, currentItem: tree.relativePath))
                switch trash(tree, finder: finder, chain: trashChain, folderIDs: found.folderIDs) {
                case .success(let folders):
                    removed += folders
                    // Its "._" file goes with it: left behind, it would belong to nothing.
                    if let problem = trashMetadataFile(of: tree, chain: trashChain, folderIDs: found.folderIDs) {
                        problems.append(problem)
                    }
                case .failure(let problem):
                    problems.append(problem)
                }
            }
            trashChain.closeAll()
            problems += finder.leftoverProblems(subfolders: plan.subfolders, removed: Set(removed.map(\.path)))
        }

        return report()
    }

    /// Trashes one empty folder tree after confirming, from a fresh look at the disk, that it still
    /// holds nothing but folders and metadata.
    func trash(
        _ tree: EmptyTree, finder: EmptyFolderFinder, chain: FolderChain, folderIDs: [String: FileID]
    ) -> Result<[RemovedFolder], FlattenProblem> {
        func kept(_ message: String) -> Result<[RemovedFolder], FlattenProblem> {
            .failure(FlattenProblem(path: tree.relativePath, message: message, stage: .trash))
        }
        let parent: Int32
        switch chain.handle(for: PathUtilities.parent(tree.relativePath), expected: folderIDs) {
        case .success(let fd):
            parent = fd
        case .failure(.replaced):
            return kept(localized("Not moved to the Trash: a folder it’s in was replaced, or turned into a link."))
        case .failure(.cannotOpen(_, let failure)):
            return kept(localized("Not moved to the Trash: a final check couldn’t read it (\(failure.description))."))
        }
        let verified: EmptyFolderFinder.Verified
        switch finder.verifyEmptyTree(PathUtilities.lastComponent(tree.relativePath), in: parent, relativePath: tree.relativePath) {
        case .success(let found): verified = found
        case .failure(let problem): return .failure(problem)
        }
        defer { close(verified.handle) }

        // The Trash takes items only by path: use the folder's own path as the system has it now,
        // with no link in it, and check that it still leads to this very folder.
        guard let path = FileSystemPrimitives.path(of: verified.handle),
              case .success(let st) = FileSystemPrimitives.lstatEntry(path), st.id == verified.id
        else {
            return kept(localized("Not moved to the Trash: a final check couldn’t tell where it is."))
        }
        do {
            let trashURL = try trasher.trash(URL(fileURLWithPath: path, isDirectory: true))
            return .success(verified.tree.directories.map { folder in
                RemovedFolder(
                    path: folder,
                    trashedWith: verified.tree.relativePath,
                    trashURL: folder == verified.tree.relativePath ? trashURL : nil)
            })
        } catch {
            return kept(localized("Couldn’t move this empty folder to the Trash: \(error.localizedDescription)"))
        }
    }

    /// Trashes the "._" file of a folder that just went to the Trash, if there is one next to where
    /// the folder was. (On exFAT/FAT disks the system has already carried it along.)
    private func trashMetadataFile(of tree: EmptyTree, chain: FolderChain, folderIDs: [String: FileID]) -> FlattenProblem? {
        let parentRel = PathUtilities.parent(tree.relativePath)
        let name = AppleDouble.prefix + PathUtilities.lastComponent(tree.relativePath)
        guard case .success(let parent) = chain.handle(for: parentRel, expected: folderIDs),
              case .success(let file) = FileSystemPrimitives.lstatEntry(name, in: parent), file.type == .regular
        else { return nil }
        let rel = parentRel.isEmpty ? name : parentRel + "/" + name
        guard let parentPath = FileSystemPrimitives.path(of: parent),
              case .success(let st) = FileSystemPrimitives.lstatEntry(parentPath + "/" + name), st.id == file.id
        else {
            return FlattenProblem(path: rel, message: localized("Couldn’t move this “._” metadata file to the Trash with its folder."), stage: .trash)
        }
        do {
            _ = try trasher.trash(URL(fileURLWithPath: parentPath + "/" + name, isDirectory: false))
            return nil
        } catch {
            return FlattenProblem(
                path: rel,
                message: localized("Couldn’t move this “._” metadata file to the Trash with its folder: \(error.localizedDescription)"),
                stage: .trash)
        }
    }

    /// For each name, the number to try first for the next item with that name: every lower one is
    /// already taken. Keyed by the name's exact bytes, as the disk may tell apart names that Swift
    /// calls equal ("é" and "e" + combining accent).
    struct NextNumbers {
        private var numbers: [[UInt8]: Int] = [:]

        subscript(name: String) -> Int {
            get { numbers[Array(name.utf8)] ?? 1 }
            set { numbers[Array(name.utf8)] = newValue }
        }
    }

    /// Moves `name` from the open folder `folder` into `root` under the same name, or the first free
    /// "name-2", "name-3", … Never replaces an existing item. Returns the name used.
    ///
    /// A name also counts as taken when its "._" partner is there ("._photo.jpg" for "photo.jpg",
    /// and the other way round). On exFAT/FAT disks the system moves "._name" along with "name",
    /// replacing or deleting the one already there; on any disk, "._name" holds the metadata of
    /// "name", so a file must not arrive next to a stranger's.
    ///
    /// `nextNumbers` lets the 1,000th file with the same name go straight to "name-1000" instead
    /// of trying all the names before it again.
    static func moveIntoRoot(
        _ name: String, from folder: Int32, root: Int32, nextNumbers: inout NextNumbers
    ) -> Result<String, POSIXFailure> {
        var number = nextNumbers[name]
        for _ in 0..<100_000 {
            let candidate = number == 1 ? name : CollisionNaming.name(name, number: number)
            if FileSystemPrimitives.exists(AppleDouble.partnerName(of: candidate), in: root) {
                number += 1
                continue
            }
            switch FileSystemPrimitives.renameWithoutReplacing(name, in: folder, to: candidate, in: root) {
            case .moved:
                nextNumbers[name] = number + 1
                return .success(candidate)
            case .destinationExists: number += 1
            case .failed(let failure): return .failure(failure)
            }
        }
        return .failure(POSIXFailure(code: EEXIST))
    }

    /// Moves an item's "._" file `companion` from `folder` into `root` as "._" + `finalName`, the
    /// item's new name. Returns that name, or nil if the file has gone meanwhile.
    static func moveCompanion(
        _ companion: String, from folder: Int32, finalName: String, root: Int32
    ) -> Result<String?, POSIXFailure> {
        let wanted = AppleDouble.prefix + finalName
        // On exFAT/FAT disks the system has carried it along with the item.
        guard FileSystemPrimitives.exists(companion, in: folder) else {
            return .success(FileSystemPrimitives.isRegularFile(wanted, in: root) ? wanted : nil)
        }
        // The item only took a name whose "._" partner was free, so this is the one name to use:
        // under any other it would belong to a different item.
        switch FileSystemPrimitives.renameWithoutReplacing(companion, in: folder, to: wanted, in: root) {
        case .moved: return .success(wanted)
        case .destinationExists: return .failure(POSIXFailure(code: EEXIST))
        case .failed(let failure): return .failure(failure)
        }
    }
}

extension FlattenProblem: Error {}
