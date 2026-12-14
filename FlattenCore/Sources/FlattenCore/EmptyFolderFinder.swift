import Foundation

/// A folder whose whole subtree holds nothing but folders and disposable metadata (.DS_Store).
struct EmptyTree: Sendable, Hashable {
    let relativePath: String
    /// The folder itself and every folder inside it, outermost first.
    let directories: [String]
}

/// Finds the folders under the root that are empty once flattening has moved everything out.
struct EmptyFolderFinder {
    let rootPath: String
    let rootDevice: dev_t
    let options: FlattenOptions

    /// The outermost empty folders under the root (never the root itself). Trashing each of these
    /// removes every empty folder, with the nested ones travelling inside their parent.
    func findEmptyTrees() -> [EmptyTree] {
        analyze(relativePath: "", isRoot: true).candidates
    }

    /// Re-examines a folder from scratch, right before it is trashed. Returns nil unless it is
    /// still a plain folder on the same volume whose subtree holds only folders and metadata.
    func verifyEmptyTree(at relativePath: String) -> EmptyTree? {
        let path = rootPath + "/" + relativePath
        guard case .success(let st) = FileSystemPrimitives.lstatEntry(path),
              st.type == .directory, st.device == rootDevice,
              !FileSystemPrimitives.isPackage(path) else { return nil }
        let result = analyze(relativePath: relativePath, isRoot: false)
        guard result.isEmpty else { return nil }
        return EmptyTree(relativePath: relativePath, directories: result.directories)
    }

    /// Subfolders that were supposed to be emptied but still directly hold something, and what.
    func leftoverProblems(subfolders: [String], removed: Set<String>) -> [FlattenProblem] {
        var problems: [FlattenProblem] = []
        for folder in subfolders where !removed.contains(folder) {
            let path = rootPath + "/" + folder
            guard case .success(let st) = FileSystemPrimitives.lstatEntry(path), st.type == .directory,
                  case .success(let names) = FileSystemPrimitives.listDirectory(path) else { continue }
            let siblings = Set(names)
            // Subfolders are reported on their own, so list only what keeps this folder itself.
            let leftovers = names.sorted(by: Ordering.finder).filter { name in
                !isDisposable(name, in: path, siblings: siblings) && !isPlainSubfolder(path + "/" + name)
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

    private func analyze(relativePath: String, isRoot: Bool) -> Analysis {
        let path = isRoot ? rootPath : rootPath + "/" + relativePath
        // Anything we can't read counts as not empty.
        guard case .success(let names) = FileSystemPrimitives.listDirectory(path) else {
            return Analysis(isEmpty: false, directories: [], candidates: [])
        }
        let siblings = Set(names)
        var isEmpty = true
        var emptyChildren: [EmptyTree] = []
        var deeperCandidates: [EmptyTree] = []

        for name in names.sorted(by: Ordering.finder) {
            if !isRoot && isDisposable(name, in: path, siblings: siblings) { continue }
            let childPath = path + "/" + name
            guard isPlainSubfolder(childPath) else {
                isEmpty = false
                continue
            }
            let childRel = isRoot ? name : relativePath + "/" + name
            let child = analyze(relativePath: childRel, isRoot: false)
            if child.isEmpty {
                emptyChildren.append(EmptyTree(relativePath: childRel, directories: child.directories))
            } else {
                isEmpty = false
                deeperCandidates += child.candidates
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

    /// A real folder on the same volume that Finder doesn't present as a file.
    private func isPlainSubfolder(_ path: String) -> Bool {
        guard case .success(let st) = FileSystemPrimitives.lstatEntry(path) else { return false }
        return st.type == .directory && st.device == rootDevice && !FileSystemPrimitives.isPackage(path)
    }

    /// .DS_Store, its "._" file, and the "._" file of a subfolder: folder metadata, not content.
    func isDisposable(_ name: String, in folderPath: String, siblings: Set<String>) -> Bool {
        if options.metadataNames.contains(name) { return true }
        guard let companion = AppleDouble.companionName(of: name) else { return false }
        if options.metadataNames.contains(companion) { return true }
        return siblings.contains(companion) && isPlainSubfolder(folderPath + "/" + companion)
    }
}
