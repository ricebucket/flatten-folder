import Darwin
import Foundation
import Testing
@testable import FlattenCore

/// Someone who can change the folder while it's being flattened (between the scan and the move,
/// say, while the confirmation is up) must not be able to lead the work outside it.
@Suite struct ChangingFolderTests {
    @Test func aFolderSwappedForALinkAfterTheScanIsLeftAlone() throws {
        let box = try Sandbox()
        let outside = PathUtilities.cleanPath(box.base) + "/Outside"
        try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
        try Data("private".utf8).write(to: URL(fileURLWithPath: outside + "/Taxes 2025.pdf"))
        try box.file("a/Taxes 2025.pdf", "decoy")
        try box.file("b/keep.txt", "keep")
        let plan = try box.plan()

        try FileManager.default.moveItem(atPath: box.path("a"), toPath: PathUtilities.cleanPath(box.base) + "/a-away")
        guard symlink(outside, box.path("a")) == 0 else { return }  // no links on this volume
        let report = box.run(plan)

        #expect(FileManager.default.contents(atPath: outside + "/Taxes 2025.pdf") == Data("private".utf8))
        #expect(!box.exists("Taxes 2025.pdf"))
        #expect(box.contents("keep.txt") == "keep")
        let problem = try #require(report.problems.first { $0.path == "a" })
        #expect(problem.stage == .move)
        #expect(problem.message.contains("link"))
        #expect(box.trashNames() == ["b"])
    }

    @Test func aFolderReplacedAfterTheScanIsLeftAlone() throws {
        let box = try Sandbox()
        try box.file("a/one.txt", "1")
        let plan = try box.plan()

        try FileManager.default.moveItem(atPath: box.rootPath, toPath: PathUtilities.cleanPath(box.base) + "/X-away")
        try box.file("a/one.txt", "new")  // another folder, by the same name
        let report = box.run(plan)

        #expect(report.moved.isEmpty)
        #expect(box.contents("a/one.txt") == "new")
        #expect(report.problems.map(\.path) == [""])
        #expect(report.problems.first?.message.contains("moved or replaced") == true)
        #expect(box.trashNames().isEmpty)
    }

    @Test func aFolderSwappedForALinkDuringTheScanIsLeftAlone() throws {
        let box = try Sandbox()
        let outside = PathUtilities.cleanPath(box.base) + "/Private"
        try FileManager.default.createDirectory(atPath: outside + "/Deeper", withIntermediateDirectories: true)
        try Data("secret 1".utf8).write(to: URL(fileURLWithPath: outside + "/one.txt"))
        try Data("secret 2".utf8).write(to: URL(fileURLWithPath: outside + "/Deeper/two.txt"))
        try box.dir("0 first")  // scanned before "a"
        try box.dir("a")
        var swapped = false
        let plan = try FlattenPlanner().makePlan(for: box.root, progress: { _ in
            guard !swapped else { return }
            swapped = true  // "a" was found as a folder, and is replaced before it's opened
            try? FileManager.default.moveItem(atPath: box.path("a"), toPath: PathUtilities.cleanPath(box.base) + "/a-away")
            if symlink(outside, box.path("a")) != 0 { swapped = false }
        })
        guard swapped else { return }  // no links on this volume

        #expect(plan.moves.isEmpty)
        #expect(plan.problems.contains { $0.path == "a" && $0.stage == .scan })
        let report = box.run(plan)
        #expect(report.moved.isEmpty)
        #expect(!box.exists("one.txt"))
        #expect(FileSystemPrimitives.exists(outside + "/Deeper/two.txt"))
    }

    @Test func aFolderSwappedForALinkBeforeTrashingIsLeftAlone() throws {
        let box = try Sandbox()
        let outside = PathUtilities.cleanPath(box.base) + "/Outside"
        try FileManager.default.createDirectory(atPath: outside + "/b", withIntermediateDirectories: true)
        try Data("view settings".utf8).write(to: URL(fileURLWithPath: outside + "/b/.DS_Store"))
        // "a" keeps a locked file, so "a/b" goes to the Trash on its own.
        let locked = try box.file("a/locked.txt", "locked")
        try box.dir("a/b")
        guard chflags(locked, UInt32(UF_IMMUTABLE)) == 0 else { return }  // no file flags on this volume
        let plan = try box.plan()

        var swapped = false
        let report = FlattenExecutor(trasher: FakeTrasher(folder: box.trash)).run(plan, progress: { update in
            // After the search for empty folders, right before "a/b" goes.
            guard update.stage == .removingFolders, update.currentItem == "a/b", !swapped else { return }
            chflags(locked, 0)
            try? FileManager.default.moveItem(atPath: box.path("a"), toPath: PathUtilities.cleanPath(box.base) + "/a-away")
            swapped = symlink(outside, box.path("a")) == 0
        })
        guard swapped else { return }  // no links on this volume

        #expect(FileSystemPrimitives.exists(outside + "/b/.DS_Store"))
        #expect(box.trashNames().isEmpty)
        #expect(report.removedFolders.isEmpty)
        #expect(report.problems.contains { $0.path == "a/b" && $0.stage == .trash })
    }

    /// Folders are opened one level at a time, so a path longer than the system's limit for a
    /// whole path (1,024 bytes) is no obstacle.
    @Test func foldersDeeperThanTheLongestPathAreFlattened() throws {
        let box = try Sandbox()
        var fd = open(box.rootPath, O_RDONLY | O_DIRECTORY)
        try #require(fd >= 0)
        let name = String(repeating: "d", count: 200)
        var depth = 0
        while box.rootPath.utf8.count + depth * (name.utf8.count + 1) < 1_300 {
            try #require(mkdirat(fd, name, 0o755) == 0)
            let next = openat(fd, name, O_RDONLY | O_DIRECTORY)
            close(fd)
            fd = next
            try #require(fd >= 0)
            depth += 1
        }
        let file = openat(fd, "deep.txt", O_WRONLY | O_CREAT, 0o644)
        close(file)
        close(fd)

        let report = try box.flatten()

        #expect(box.exists("deep.txt"))
        #expect(box.trashNames() == [name])
        #expect(report.problems.isEmpty)
        // Clear the deep folders now: deleting them by path, as the sandbox does, would fail.
        removeTree(name, in: box.trashPath)
    }

    private func removeTree(_ name: String, in parentPath: String) {
        let parent = open(parentPath, O_RDONLY | O_DIRECTORY)
        guard parent >= 0 else { return }
        defer { close(parent) }
        removeTree(name, in: parent)
    }

    private func removeTree(_ name: String, in parent: Int32) {
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if fd >= 0 {
            if case .success(let names) = FileSystemPrimitives.listDirectory(fd) {
                for child in names { removeTree(child, in: fd) }
            }
            close(fd)
            unlinkat(parent, name, AT_REMOVEDIR)
        } else {
            unlinkat(parent, name, 0)
        }
    }
}
