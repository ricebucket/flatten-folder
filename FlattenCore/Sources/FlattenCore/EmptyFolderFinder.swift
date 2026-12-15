import Foundation

/// A folder whose whole subtree holds nothing but folders and disposable metadata (.DS_Store).
struct EmptyTree: Sendable, Hashable {
    let relativePath: String
    /// The folder itself and every folder inside it, outermost first.
    let directories: [String]
}

/// Finds the folders under the root that are empty once flattening has moved everything out.
/// It looks through folder handles, never through a link.
struct EmptyFolderFinder {
    let rootPath: String
    /// An open handle on the root, which stays the caller's to close.
    let root: Int32
    let rootDevice: dev_t
    let options: FlattenOptions
    /// Relative paths of items that count as content although they look like metadata: "._" files
    /// whose file has moved on without them.
    var keep: Set<String> = []

    struct Found {
        /// The outermost empty folders under the root (never the root itself). Trashing each of
        /// these removes every empty folder, with the nested ones travelling inside their parent.
        let trees: [EmptyTree]
        /// The identity of every folder looked at, by relative path, to reach them again safely.
        let folderIDs: [String: FileID]
    }

    func findEmptyTrees() -> Found {
        var ids: [String: FileID] = [:]
        let analysis = analyze(root, relativePath: "", isRoot: true, ids: &ids)
        return Found(trees: analysis.candidates, folderIDs: ids)
    }

    /// A folder that passed the final check, with a handle open on it for the caller to close.
    struct Verified {
        let tree: EmptyTree
        let handle: Int32
        let id: FileID
    }

    /// Re-examines the folder `name` inside the open folder `parent` from scratch, right before it is
    /// trashed: it must still be a plain folder on the same volume whose subtree holds only folders
    /// and metadata. If it isn't, the problem says why it stays.
    func verifyEmptyTree(_ name: String, in parent: Int32, relativePath: String) -> Result<Verified, FlattenProblem> {
        func kept(_ message: String) -> Result<Verified, FlattenProblem> {
            .failure(FlattenProblem(path: relativePath, message: message, stage: .trash))
        }
        let notPlain = localized("Not moved to the Trash: a final check found it is no longer a plain folder.")
        let st: EntryStat
        switch FileSystemPrimitives.lstatEntry(name, in: parent) {
        case .success(let found): st = found
        case .failure(let failure):
            return kept(localized("Not moved to the Trash: a final check couldn’t read it (\(failure.description))."))
        }
        guard st.type == .directory, st.device == rootDevice, !FileSystemPrimitives.isPackage(rootPath + "/" + relativePath) else {
            return kept(notPlain)
        }
        let folder: Int32
        switch FileSystemPrimitives.openFolder(name, in: parent) {
        case .success(let fd): folder = fd
        case .failure(let failure) where failure.code == ELOOP || failure.code == ENOTDIR:
            return kept(notPlain)
        case .failure(let failure):
            return kept(localized("Not moved to the Trash: a final check couldn’t read it (\(failure.description))."))
        }
        guard case .success(let opened) = FileSystemPrimitives.fstatEntry(folder), opened.id == st.id else {
            close(folder)
            return kept(notPlain)
        }
        if case .failure(let failure) = FileSystemPrimitives.listDirectory(folder) {
            close(folder)
            return kept(localized("Not moved to the Trash: a final check couldn’t read it (\(failure.description))."))
        }
        var ids: [String: FileID] = [:]
        let result = analyze(folder, relativePath: relativePath, isRoot: false, ids: &ids)
        guard result.isEmpty else {
            close(folder)
            return kept(localized("Not moved to the Trash: a final check found it is no longer empty."))
        }
        return .success(Verified(
            tree: EmptyTree(relativePath: relativePath, directories: result.directories), handle: folder, id: st.id))
    }

    /// Subfolders that were supposed to be emptied but still directly hold something, and what.
    /// This only reads names for the report.
    func leftoverProblems(subfolders: [String], removed: Set<String>) -> [FlattenProblem] {
        var problems: [FlattenProblem] = []
        for folder in subfolders where !removed.contains(folder) {
            let path = rootPath + "/" + folder
            guard case .success(let st) = FileSystemPrimitives.lstatEntry(path), st.type == .directory,
                  case .success(let names) = FileSystemPrimitives.listDirectory(path) else { continue }
            // Subfolders are reported on their own, so list only what keeps this folder itself.
            let leftovers = names.sorted(by: Ordering.finder).filter { name in
                let childPath = path + "/" + name
                return keep.contains(folder + "/" + name)
                    || (!isDisposable(name, atPath: childPath) && !isPlainSubfolder(atPath: childPath))
            }
            guard !leftovers.isEmpty else { continue }
            let firstFew = leftovers.prefix(3).map(ReportQuoting.inline)
            var shown = firstFew.dropFirst().reduce(firstFew[0]) { localized("\($0), \($1)") }
            if leftovers.count > 3 {
                shown = localized("\(shown) and \(leftovers.count - 3) more")
            }
            problems.append(FlattenProblem(
                path: folder, message: localized("Folder kept: it still contains \(shown)."), stage: .leftover))
        }
        return problems
    }

    private struct Analysis {
        var isEmpty: Bool
        var directories: [String]
        var candidates: [EmptyTree]
    }

    private func analyze(_ folder: Int32, relativePath: String, isRoot: Bool, ids: inout [String: FileID]) -> Analysis {
        // Anything we can't read counts as not empty.
        guard case .success(let names) = FileSystemPrimitives.listDirectory(folder) else {
            return Analysis(isEmpty: false, directories: [], candidates: [])
        }
        var isEmpty = true
        var emptyChildren: [EmptyTree] = []
        var deeperCandidates: [EmptyTree] = []

        for name in names.sorted(by: Ordering.finder) {
            let childRel = isRoot ? name : relativePath + "/" + name
            if isRoot {
                // In the root, only its own metadata is skipped: a ".localized" folder stays with it.
                if options.metadataNames.contains(name) { continue }
            } else if keep.contains(childRel) {
                isEmpty = false
                continue
            } else if isDisposable(name, in: folder) {
                continue
            }
            guard case .success(let st) = FileSystemPrimitives.lstatEntry(name, in: folder),
                  st.type == .directory, st.device == rootDevice,
                  !FileSystemPrimitives.isPackage(rootPath + "/" + childRel),
                  case .success(let child) = FileSystemPrimitives.openFolder(name, in: folder)
            else {
                isEmpty = false
                continue
            }
            var childAnalysis = Analysis(isEmpty: false, directories: [], candidates: [])
            if case .success(let opened) = FileSystemPrimitives.fstatEntry(child), opened.id == st.id {
                ids[childRel] = st.id
                childAnalysis = analyze(child, relativePath: childRel, isRoot: false, ids: &ids)
            }
            close(child)
            if childAnalysis.isEmpty {
                emptyChildren.append(EmptyTree(relativePath: childRel, directories: childAnalysis.directories))
            } else {
                isEmpty = false
                deeperCandidates += childAnalysis.candidates
            }
        }

        if isRoot || !isEmpty {
            return Analysis(isEmpty: false, directories: [], candidates: deeperCandidates + emptyChildren)
        }
        return Analysis(
            isEmpty: true,
            directories: [relativePath] + emptyChildren.flatMap(\.directories),
            candidates: [])
    }

    /// Folder metadata, not content: .DS_Store and the like, and "._" files. A "._" file left in a
    /// subfolder belongs to the folder next to it, or to a file that is gone (an orphan); while its
    /// file is still there, that file keeps the folder anyway.
    private func isDisposable(_ name: String, in folder: Int32) -> Bool {
        if options.metadataNames.contains(name) { return true }
        guard AppleDouble.companionName(of: name) != nil else { return false }
        return FileSystemPrimitives.isRegularFile(name, in: folder)
    }

    private func isDisposable(_ name: String, atPath path: String) -> Bool {
        if options.metadataNames.contains(name) { return true }
        guard AppleDouble.companionName(of: name) != nil,
              case .success(let st) = FileSystemPrimitives.lstatEntry(path) else { return false }
        return st.type == .regular
    }

    /// A real folder on the same volume that Finder doesn't present as a file.
    private func isPlainSubfolder(atPath path: String) -> Bool {
        guard case .success(let st) = FileSystemPrimitives.lstatEntry(path) else { return false }
        return st.type == .directory && st.device == rootDevice && !FileSystemPrimitives.isPackage(path)
    }
}
