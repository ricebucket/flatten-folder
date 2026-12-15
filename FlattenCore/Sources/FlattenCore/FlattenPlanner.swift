import Foundation

/// Scans a folder and works out what flattening it will do, without changing anything.
public struct FlattenPlanner: Sendable {
    public var options: FlattenOptions

    public init(options: FlattenOptions = FlattenOptions()) {
        self.options = options
    }

    /// - Throws: `FlattenError` if the folder can't be read, `CancellationError` if `isCancelled`
    ///   returns true.
    public func makePlan(
        for folder: URL,
        progress: ((ScanProgress) -> Void)? = nil,
        isCancelled: () -> Bool = { false }
    ) throws -> FlattenPlan {
        let givenPath = PathUtilities.cleanPath(folder)
        // Work on the folder the path really leads to; below it, nothing is reached through a link.
        let rootPath = FileSystemPrimitives.realPath(givenPath) ?? givenPath
        FileSystemPrimitives.allowManyOpenFolders()

        let root: Int32
        switch FileSystemPrimitives.openRoot(rootPath) {
        case .success(let fd): root = fd
        case .failure(let failure) where failure.code == ENOTDIR || failure.code == ELOOP:
            throw FlattenError.notAFolder(path: rootPath)
        case .failure(let failure):
            throw FlattenError.cannotRead(path: rootPath, reason: failure.description)
        }
        defer { close(root) }

        let rootStat: EntryStat
        switch FileSystemPrimitives.fstatEntry(root) {
        case .success(let st): rootStat = st
        case .failure(let failure): throw FlattenError.cannotRead(path: rootPath, reason: failure.description)
        }
        let rootNames: [String]
        switch FileSystemPrimitives.listDirectory(root) {
        case .success(let names): rootNames = names
        case .failure(let failure): throw FlattenError.cannotRead(path: rootPath, reason: failure.description)
        }

        var moves: [PlannedMove] = []
        var subfolders: [String] = []
        var folderIDs: [String: FileID] = [:]
        var problems: [FlattenProblem] = []

        // Items directly in the root stay where they are; only its subfolders are opened up.
        for name in rootNames.sorted(by: Ordering.finder) {
            // The folder's own metadata stays with it, even a ".localized" folder of names.
            if options.metadataNames.contains(name) { continue }
            let st: EntryStat
            switch FileSystemPrimitives.lstatEntry(name, in: root) {
            case .success(let found):
                st = found
            case .failure(let failure) where failure.code == EACCES:
                // The folder can be listed but not opened, so nothing in it can be moved.
                throw FlattenError.cannotRead(path: rootPath, reason: failure.description)
            case .failure(let failure) where failure.code == ENOENT:
                continue  // gone since the folder was listed
            case .failure(let failure):
                problems.append(FlattenProblem(
                    path: name, message: localized("Couldn’t inspect this item (\(failure.description)); it stays where it is."), stage: .scan))
                continue
            }
            guard st.type == .directory else { continue }
            if st.device != rootStat.device {
                problems.append(FlattenProblem(path: name, message: localized("Skipped: it’s a separate disk or volume."), stage: .scan))
                continue
            }
            if FileSystemPrimitives.isPackage(rootPath + "/" + name) { continue }
            subfolders.append(name)
            folderIDs[name] = st.id
        }

        // On exFAT and FAT disks, names starting with "._" are the system's, for metadata: it
        // makes, moves and copies such files on its own as items are renamed.
        let dotUnderscoreNamesAreTheSystems = FileSystemPrimitives.keepsMetadataInDotUnderscoreFiles(root)

        // Breadth-first through the subfolders, each opened by name inside the one above it.
        let chain = FolderChain(root: root)
        defer { chain.closeAll() }
        var leftAlone: Set<String> = []
        var next = 0
        while next < subfolders.count {
            if isCancelled() { throw CancellationError() }
            let folderRel = subfolders[next]
            next += 1
            if PathUtilities.isInside(folderRel, anyOf: leftAlone) { continue }

            let folder: Int32
            switch chain.handle(for: folderRel, expected: folderIDs) {
            case .success(let fd):
                folder = fd
            case .failure(let failure):
                leftAlone.insert(failure.folder)
                switch failure {
                case .replaced(let changed):
                    problems.append(FlattenProblem(
                        path: changed,
                        message: localized("Left alone: it was replaced, or turned into a link, while it was being scanned."),
                        stage: .scan))
                case .cannotOpen(let changed, let error):
                    problems.append(FlattenProblem(
                        path: changed,
                        message: localized("Couldn’t read this folder (\(error.description)), so it and its contents stay where they are."),
                        stage: .scan))
                }
                continue
            }

            let names: [String]
            switch FileSystemPrimitives.listDirectory(folder) {
            case .success(let found): names = found
            case .failure(let failure):
                problems.append(FlattenProblem(
                    path: folderRel,
                    message: localized("Couldn’t read this folder (\(failure.description)), so it and its contents stay where they are."),
                    stage: .scan))
                continue
            }

            for name in names.sorted(by: Ordering.finder) {
                let rel = folderRel + "/" + name
                if options.metadataNames.contains(name) { continue }

                let st: EntryStat
                switch FileSystemPrimitives.lstatEntry(name, in: folder) {
                case .success(let found): st = found
                case .failure(let failure):
                    problems.append(FlattenProblem(
                        path: rel, message: localized("Couldn’t inspect this item (\(failure.description)); it stays where it is."), stage: .scan))
                    continue
                }
                // A "._" file is metadata, not an item of its own: it travels with its file, or,
                // when it belongs to a folder or to nothing here, it's clutter that stays with
                // its folder, like .DS_Store.
                let isDotUnderscoreName = AppleDouble.companionName(of: name) != nil
                if st.type == .regular, isDotUnderscoreName { continue }
                let isPlainSubfolder = st.type == .directory && st.device == rootStat.device
                    && !FileSystemPrimitives.isPackage(rootPath + "/" + rel)
                if isDotUnderscoreName, dotUnderscoreNamesAreTheSystems, !isPlainSubfolder {
                    problems.append(FlattenProblem(
                        path: rel,
                        message: localized("Skipped: on this disk, names starting with “._” are kept for metadata files."),
                        stage: .scan))
                    continue
                }

                switch st.type {
                case .directory:
                    if st.device != rootStat.device {
                        problems.append(FlattenProblem(path: rel, message: localized("Skipped: it’s a separate disk or volume."), stage: .scan))
                    } else if FileSystemPrimitives.isPackage(rootPath + "/" + rel) {
                        moves.append(PlannedMove(relativePath: rel, kind: .package))
                    } else {
                        subfolders.append(rel)
                        folderIDs[rel] = st.id
                    }
                case .regular:
                    moves.append(PlannedMove(relativePath: rel, kind: .file))
                case .symlink:
                    moves.append(PlannedMove(relativePath: rel, kind: .symlink))
                case .other:
                    moves.append(PlannedMove(relativePath: rel, kind: .other))
                }
            }
            progress?(ScanProgress(foldersScanned: next, itemsFound: moves.count, currentFolder: folderRel))
        }

        moves.sort(by: PlannedMove.processingOrder)

        return FlattenPlan(
            rootPath: rootPath,
            rootDevice: rootStat.device,
            rootID: rootStat.id,
            folderIDs: folderIDs,
            moves: moves,
            subfolders: subfolders,
            problems: problems)
    }
}
