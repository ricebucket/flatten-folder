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
        let rootPath = PathUtilities.cleanPath(folder)
        let rootStat: EntryStat
        switch FileSystemPrimitives.lstatEntry(rootPath) {
        case .success(let st): rootStat = st
        case .failure(let failure): throw FlattenError.cannotRead(path: rootPath, reason: failure.description)
        }
        guard rootStat.type == .directory else { throw FlattenError.notAFolder(path: rootPath) }

        let rootNames: [String]
        switch FileSystemPrimitives.listDirectory(rootPath) {
        case .success(let names): rootNames = names
        case .failure(let failure): throw FlattenError.cannotRead(path: rootPath, reason: failure.description)
        }

        var moves: [PlannedMove] = []
        var subfolders: [String] = []
        var problems: [FlattenProblem] = []

        // Items directly in the root stay where they are; only its subfolders are opened up.
        for name in rootNames.sorted(by: Ordering.finder) {
            let path = rootPath + "/" + name
            guard case .success(let st) = FileSystemPrimitives.lstatEntry(path), st.type == .directory else { continue }
            if st.device != rootStat.device {
                problems.append(FlattenProblem(path: name, message: localized("Skipped: it’s a separate disk or volume."), stage: .scan))
                continue
            }
            if FileSystemPrimitives.isPackage(path) { continue }
            subfolders.append(name)
        }

        // Breadth-first through the subfolders.
        var next = 0
        while next < subfolders.count {
            if isCancelled() { throw CancellationError() }
            let folderRel = subfolders[next]
            next += 1
            let folderPath = rootPath + "/" + folderRel

            let names: [String]
            switch FileSystemPrimitives.listDirectory(folderPath) {
            case .success(let found): names = found
            case .failure(let failure):
                problems.append(FlattenProblem(
                    path: folderRel,
                    message: localized("Couldn’t read this folder (\(failure.description)), so it and its contents stay where they are."),
                    stage: .scan))
                continue
            }
            let siblings = Set(names)

            for name in names.sorted(by: Ordering.finder) {
                let rel = folderRel + "/" + name
                let path = rootPath + "/" + rel

                if options.metadataNames.contains(name) { continue }
                // A "._name" next to "name" either travels with it (files, packages) or is metadata of
                // a subfolder that will be trashed. Orphaned ones are ordinary hidden files.
                if let companion = AppleDouble.companionName(of: name),
                   siblings.contains(companion) || options.metadataNames.contains(companion) {
                    continue
                }

                let st: EntryStat
                switch FileSystemPrimitives.lstatEntry(path) {
                case .success(let found): st = found
                case .failure(let failure):
                    problems.append(FlattenProblem(
                        path: rel, message: localized("Couldn’t inspect this item (\(failure.description)); it stays where it is."), stage: .scan))
                    continue
                }
                let hasCompanion = siblings.contains(AppleDouble.prefix + name)

                switch st.type {
                case .directory:
                    if st.device != rootStat.device {
                        problems.append(FlattenProblem(path: rel, message: localized("Skipped: it’s a separate disk or volume."), stage: .scan))
                    } else if FileSystemPrimitives.isPackage(path) {
                        moves.append(PlannedMove(relativePath: rel, kind: .package, hasAppleDoubleCompanion: hasCompanion))
                    } else {
                        subfolders.append(rel)
                    }
                case .regular:
                    moves.append(PlannedMove(relativePath: rel, kind: .file, hasAppleDoubleCompanion: hasCompanion))
                case .symlink:
                    moves.append(PlannedMove(relativePath: rel, kind: .symlink, hasAppleDoubleCompanion: hasCompanion))
                case .other:
                    moves.append(PlannedMove(relativePath: rel, kind: .other, hasAppleDoubleCompanion: hasCompanion))
                }
            }
            progress?(ScanProgress(foldersScanned: next, itemsFound: moves.count, currentFolder: folderRel))
        }

        moves.sort(by: PlannedMove.processingOrder)

        return FlattenPlan(
            rootPath: rootPath,
            rootDevice: rootStat.device,
            moves: moves,
            subfolders: subfolders,
            problems: problems)
    }
}
