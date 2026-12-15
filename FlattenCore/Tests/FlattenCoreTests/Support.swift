import Darwin
import Foundation
import Testing
@testable import FlattenCore

/// A scratch tree for one test: `<base>/X` is the folder being flattened and `<base>/Trash`
/// stands in for the Trash, so tests never touch the real one.
///
/// Set FLATTEN_TEST_DIR to run the suite somewhere else, e.g. on a mounted exFAT disk image.
final class Sandbox {
    let base: URL
    let root: URL
    let trash: URL

    init() throws {
        let given = ProcessInfo.processInfo.environment["FLATTEN_TEST_DIR"]
            ?? PathUtilities.cleanPath(FileManager.default.temporaryDirectory)
        // The real path (/private/var/…, not /var/…), as the planner reports the folder by it.
        let parent = URL(fileURLWithPath: FileSystemPrimitives.realPath(given) ?? given, isDirectory: true)
        base = parent.appendingPathComponent("flatten-test-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("X", isDirectory: true)
        trash = base.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    }

    deinit {
        // Unlock locked files first, or they would block deletion.
        Self.unlockAll(PathUtilities.cleanPath(base))
        try? FileManager.default.removeItem(at: base)
    }

    /// Reads folders directly: Foundation's listing hides a "._" file whose partner is beside it.
    private static func unlockAll(_ path: String) {
        chflags(path, 0)
        guard case .success(let st) = FileSystemPrimitives.lstatEntry(path), st.type == .directory,
              case .success(let names) = FileSystemPrimitives.listDirectory(path) else { return }
        for name in names { unlockAll(path + "/" + name) }
    }

    var rootPath: String { PathUtilities.cleanPath(root) }
    var trashPath: String { PathUtilities.cleanPath(trash) }

    func path(_ rel: String) -> String { rel.isEmpty ? rootPath : rootPath + "/" + rel }

    @discardableResult
    func file(_ rel: String, _ contents: String = "", modified: Date? = nil, created: Date? = nil) throws -> String {
        let path = path(rel)
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: URL(fileURLWithPath: path))
        var attributes: [FileAttributeKey: Any] = [:]
        if let modified { attributes[.modificationDate] = modified }
        if let created { attributes[.creationDate] = created }
        if !attributes.isEmpty { try FileManager.default.setAttributes(attributes, ofItemAtPath: path) }
        return path
    }

    func dir(_ rel: String) throws {
        try FileManager.default.createDirectory(atPath: path(rel), withIntermediateDirectories: true)
    }

    /// False if the volume doesn't support symbolic links.
    func symlink(_ rel: String, to destination: String) throws -> Bool {
        try FileManager.default.createDirectory(
            atPath: (path(rel) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        return Darwin.symlink(destination, path(rel)) == 0
    }

    func exists(_ rel: String) -> Bool { FileSystemPrimitives.exists(path(rel)) }

    /// True on exFAT and FAT disks, where macOS keeps attributes in "._" files and moves them itself.
    var keepsMetadataInDotUnderscoreFiles: Bool {
        let fd = open(rootPath, O_RDONLY | O_DIRECTORY)
        defer { close(fd) }
        return FileSystemPrimitives.keepsMetadataInDotUnderscoreFiles(fd)
    }

    /// Deletes every "._" file in the tree. On exFAT/FAT disks macOS writes one next to nearly
    /// every item it creates, holding attributes such as where a file came from; tests that compare
    /// whole reports call this once they've made their files. Other disks have none.
    func removeAutomaticMetadataFiles(in rel: String = "") {
        guard case .success(let names) = FileSystemPrimitives.listDirectory(path(rel)) else { return }
        for name in names {
            let child = rel.isEmpty ? name : rel + "/" + name
            if AppleDouble.companionName(of: name) != nil {
                // exFAT lists a name written precomposed ("é") decomposed, and deletes a "._" file
                // only by the precomposed spelling.
                if unlink(path(child)) != 0 { unlink(path(rel) + "/" + name.precomposedStringWithCanonicalMapping) }
            } else if case .success(let st) = FileSystemPrimitives.lstatEntry(path(child)), st.type == .directory {
                removeAutomaticMetadataFiles(in: child)
            }
        }
    }

    func contents(_ rel: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path(rel)) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Names directly inside a folder of the tree, sorted.
    func names(_ rel: String = "") -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path(rel))) ?? []).sorted()
    }

    func trashNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: trashPath)) ?? []).sorted()
    }

    func plan(_ options: FlattenOptions = FlattenOptions()) throws -> FlattenPlan {
        try FlattenPlanner(options: options).makePlan(for: root)
    }

    func run(_ plan: FlattenPlan, options: FlattenOptions = FlattenOptions(),
             isCancelled: () -> Bool = { false }) -> FlattenReport {
        FlattenExecutor(options: options, trasher: FakeTrasher(folder: trash)).run(plan, isCancelled: isCancelled)
    }

    func flatten(_ options: FlattenOptions = FlattenOptions()) throws -> FlattenReport {
        run(try plan(options), options: options)
    }

    /// Probes how this volume compares names.
    func volumeTreatsAsSame(_ a: String, _ b: String) throws -> Bool {
        let probe = base.appendingPathComponent("probe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: probe, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: probe) }
        let probePath = PathUtilities.cleanPath(probe)
        try Data().write(to: URL(fileURLWithPath: probePath + "/" + a))
        return FileSystemPrimitives.exists(probePath + "/" + b)
    }
}

/// Moves "trashed" items into the sandbox's Trash folder instead of the real Trash.
struct FakeTrasher: Trasher {
    let folder: URL

    func trash(_ url: URL) throws -> URL? {
        let name = url.lastPathComponent
        var destination = folder.appendingPathComponent(name, isDirectory: true)
        var number = 2
        while FileSystemPrimitives.exists(PathUtilities.cleanPath(destination)) {
            destination = folder.appendingPathComponent("\(name) \(number)", isDirectory: true)
            number += 1
        }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}

/// Modification and creation times to the nanosecond, as `lstat` reports them.
struct Timestamps: Equatable, CustomStringConvertible {
    let modified: Int
    let modifiedNanos: Int
    let created: Int
    let createdNanos: Int

    init(_ path: String) {
        var st = stat()
        lstat(path, &st)
        modified = st.st_mtimespec.tv_sec
        modifiedNanos = st.st_mtimespec.tv_nsec
        created = st.st_birthtimespec.tv_sec
        createdNanos = st.st_birthtimespec.tv_nsec
    }

    var description: String { "m=\(modified).\(modifiedNanos) c=\(created).\(createdNanos)" }
}

func inode(_ path: String) -> UInt64 {
    var st = stat()
    lstat(path, &st)
    return st.st_ino
}
