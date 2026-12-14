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
        let parent = ProcessInfo.processInfo.environment["FLATTEN_TEST_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        base = parent.appendingPathComponent("flatten-test-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("X", isDirectory: true)
        trash = base.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    }

    deinit {
        // Undo anything that would block deletion (locked files, unreadable folders) first.
        if let walker = FileManager.default.enumerator(atPath: base.path(percentEncoded: false)) {
            for case let rel as String in walker {
                let path = base.path(percentEncoded: false) + "/" + rel
                chflags(path, 0)
            }
        }
        try? FileManager.default.removeItem(at: base)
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
