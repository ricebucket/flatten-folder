import Darwin
import Foundation
import Testing
@testable import FlattenCore

@Suite struct FlattenTests {
    // MARK: - The basics

    @Test func movesNestedFilesUpAndTrashesTheEmptyFolders() throws {
        let box = try Sandbox()
        try box.file("top.txt", "top")
        try box.file("a/one.txt", "1")
        try box.file("a/b/two.txt", "2")
        try box.file("a/b/c/three.txt", "3")
        try box.file("d/four.txt", "4")
        try box.dir("e")
        try box.file("f/.DS_Store")

        let report = try box.flatten()

        #expect(box.names() == ["four.txt", "one.txt", "three.txt", "top.txt", "two.txt"])
        #expect(box.contents("three.txt") == "3")
        #expect(box.trashNames() == ["a", "d", "e", "f"])
        #expect(Set(report.removedFolders.map(\.path)) == ["a", "a/b", "a/b/c", "d", "e", "f"])
        #expect(Set(report.moved.map(\.originalPath)) == ["a/one.txt", "a/b/two.txt", "a/b/c/three.txt", "d/four.txt"])
        #expect(report.renamedCount == 0)
        #expect(report.problems.isEmpty)
        #expect(!report.stoppedEarly)
    }

    @Test func leavesItemsAlreadyInTheFolderUntouched() throws {
        let box = try Sandbox()
        let old = Date(timeIntervalSince1970: 1_000_000_000)
        try box.file("keep.txt", "keep", modified: old, created: old)
        try box.file(".DS_Store", "root metadata")
        try box.file("Root.app/Contents/Info.plist", "plist")
        _ = try box.symlink("root-link", to: "keep.txt")
        try box.file("sub/moved.txt", "moved")
        let names = ["keep.txt", ".DS_Store", "Root.app", "root-link"]
        let before = names.map { (inode(box.path($0)), Timestamps(box.path($0))) }

        let report = try box.flatten()

        let after = names.map { (inode(box.path($0)), Timestamps(box.path($0))) }
        #expect(before.map { $0.0 } == after.map { $0.0 })
        #expect(before.map { $0.1 } == after.map { $0.1 })
        #expect(box.contents("keep.txt") == "keep")
        #expect(box.contents(".DS_Store") == "root metadata")
        #expect(box.exists("Root.app/Contents/Info.plist"))
        #expect(report.moved.map(\.originalPath) == ["sub/moved.txt"])
    }

    @Test func preservesModificationAndCreationDates() throws {
        let box = try Sandbox()
        let modified = Date(timeIntervalSince1970: 1_234_567_890.25)
        let created = Date(timeIntervalSince1970: 1_111_111_111.5)
        try box.file("a/b/old.txt", "x", modified: modified, created: created)
        try box.file("a/photo.jpg", "y", modified: modified, created: created)
        try box.file("photo.jpg", "root")  // forces a rename
        try box.file("a/Pkg.app/Contents/Info.plist", "z", modified: modified, created: created)
        try FileManager.default.setAttributes(
            [.modificationDate: modified, .creationDate: created], ofItemAtPath: box.path("a/Pkg.app"))
        let paths = ["a/b/old.txt", "a/photo.jpg", "a/Pkg.app", "a/Pkg.app/Contents/Info.plist"]
        let before = Dictionary(uniqueKeysWithValues: paths.map { ($0, Timestamps(box.path($0))) })

        _ = try box.flatten()

        #expect(Timestamps(box.path("old.txt")) == before["a/b/old.txt"])
        #expect(Timestamps(box.path("photo-2.jpg")) == before["a/photo.jpg"])
        #expect(Timestamps(box.path("Pkg.app")) == before["a/Pkg.app"])
        #expect(Timestamps(box.path("Pkg.app/Contents/Info.plist")) == before["a/Pkg.app/Contents/Info.plist"])
        #expect(Timestamps(box.path("old.txt")).modified == 1_234_567_890)
    }

    // MARK: - Name collisions

    @Test func renamesCollisionsWithANumberSuffix() throws {
        let box = try Sandbox()
        try box.file("photo.jpg", "root")
        try box.file("photo-2.jpg", "root-2")
        try box.file("a/photo.jpg", "a")
        try box.file("b/photo.jpg", "b")
        try box.file("b/c/photo.jpg", "c")
        try box.file("b/c/notes", "notes-c")
        try box.file("d/notes", "notes-d")

        let report = try box.flatten()

        #expect(box.contents("photo.jpg") == "root")
        #expect(box.contents("photo-2.jpg") == "root-2")
        #expect(box.contents("photo-3.jpg") == "a")
        #expect(box.contents("photo-4.jpg") == "b")
        #expect(box.contents("photo-5.jpg") == "c")
        #expect(box.contents("notes") == "notes-d")  // the shallower file keeps the name
        #expect(box.contents("notes-2") == "notes-c")
        let renamed = Dictionary(uniqueKeysWithValues: report.moved.filter(\.wasRenamed).map { ($0.originalPath, $0.newName) })
        #expect(renamed == [
            "a/photo.jpg": "photo-3.jpg",
            "b/photo.jpg": "photo-4.jpg",
            "b/c/photo.jpg": "photo-5.jpg",
            "b/c/notes": "notes-2",
        ])
    }

    @Test func namesThatDifferOnlyInCaseCollideOnCaseInsensitiveVolumes() throws {
        let box = try Sandbox()
        try box.file("Readme.md", "root")
        try box.file("a/README.md", "a")
        let caseInsensitive = try box.volumeTreatsAsSame("Probe", "probe")

        let report = try box.flatten()

        if caseInsensitive {
            #expect(box.names() == ["README-2.md", "Readme.md"])
            #expect(box.contents("README-2.md") == "a")
            #expect(report.renamedCount == 1)
        } else {
            #expect(box.names() == ["README.md", "Readme.md"])
            #expect(report.renamedCount == 0)
        }
    }

    @Test func unicodeNormalizationVariantsCollideWhereTheVolumeSaysSo() throws {
        let box = try Sandbox()
        let composed = "caf\u{E9}.txt"
        let decomposed = "cafe\u{301}.txt"
        try box.file(composed, "root")
        try box.file("a/" + decomposed, "a")
        let same = try box.volumeTreatsAsSame(composed, decomposed)

        let report = try box.flatten()

        #expect(box.names().count == 2)
        #expect(Set(box.names().compactMap { box.contents($0) }) == ["root", "a"])
        #expect(report.renamedCount == (same ? 1 : 0))
        #expect(report.problems.isEmpty)
    }

    /// Each item goes straight to the next free number rather than trying every taken name again,
    /// which made thousands of files with one name take minutes.
    @Test func manyFilesWithOneNameAreNumberedInOrder() throws {
        let box = try Sandbox()
        try box.file("photo.jpg", "already here")
        for folder in 0..<400 {
            try box.file(String(format: "day %03d/photo.jpg", folder), "\(folder)")
        }

        let report = try box.flatten()

        #expect(report.moved.count == 400)
        #expect(report.renamedCount == 400)
        #expect(report.problems.isEmpty)
        for (index, item) in report.moved.enumerated() {
            #expect(item.newName == "photo-\(index + 2).jpg")
            #expect(box.contents(item.newName) == "\(index)")
        }
        #expect(box.contents("photo.jpg") == "already here")
    }

    @Test func longNamesStillGetAUniqueName() throws {
        let box = try Sandbox()
        let long = String(repeating: "n", count: 251) + ".txt"
        try box.file(long, "root")
        try box.file("a/" + long, "a")

        let report = try box.flatten()

        let moved = try #require(report.moved.first)
        #expect(moved.wasRenamed)
        #expect(moved.newName.utf8.count <= 255)
        #expect(box.contents(moved.newName) == "a")
        #expect(box.contents(long) == "root")
    }

    // MARK: - What gets moved

    @Test func dsStoreFilesStayBehindAndTheirFoldersCountAsEmpty() throws {
        let box = try Sandbox()
        try box.file(".DS_Store", "root ds")
        try box.file("a/.DS_Store", "a ds")
        try box.file("a/file.txt", "f")
        try box.file("a/b/.DS_Store", "b ds")

        let report = try box.flatten()

        #expect(box.names() == [".DS_Store", "file.txt"])
        #expect(box.contents(".DS_Store") == "root ds")
        #expect(box.trashNames() == ["a"])
        #expect(FileSystemPrimitives.exists(box.trashPath + "/a/.DS_Store"))
        #expect(FileSystemPrimitives.exists(box.trashPath + "/a/b/.DS_Store"))
        #expect(report.moved.map(\.originalPath) == ["a/file.txt"])
        #expect(report.problems.isEmpty)
    }

    @Test func customIconAndLocalizationFilesStayBehindLikeDSStore() throws {
        let box = try Sandbox()
        try box.file("a/Icon\r", "icon")
        try box.file("a/.localized", "")
        try box.file("a/b/Icon\r", "icon b")
        try box.file("a/file.txt", "f")
        try box.file("Icon\r", "root icon")

        let report = try box.flatten()

        #expect(box.names() == ["Icon\r", "file.txt"])
        #expect(box.contents("Icon\r") == "root icon")
        #expect(box.trashNames() == ["a"])
        #expect(FileSystemPrimitives.exists(box.trashPath + "/a/Icon\r"))
        #expect(FileSystemPrimitives.exists(box.trashPath + "/a/.localized"))
        #expect(report.moved.map(\.originalPath) == ["a/file.txt"])
        #expect(report.problems.isEmpty)
    }

    @Test func hiddenFilesAndFoldersAreFlattenedToo() throws {
        let box = try Sandbox()
        try box.file("a/.hidden", "h")
        try box.file("a/.config/settings.json", "s")
        try box.file(".git/HEAD", "ref")  // a hidden folder directly in the root

        let report = try box.flatten()

        #expect(box.names() == [".hidden", "HEAD", "settings.json"])
        #expect(box.trashNames() == [".git", "a"])
        #expect(report.problems.isEmpty)
    }

    @Test func packagesMoveWholeAndAreNeverOpened() throws {
        let box = try Sandbox()
        try box.file("a/Tool.app/Contents/Info.plist", "plist")
        try box.file("a/Tool.app/Contents/MacOS/tool", "bin")
        try box.file("a/b/Notes.rtfd/TXT.rtf", "rtf")

        let report = try box.flatten()

        #expect(box.names() == ["Notes.rtfd", "Tool.app"])
        #expect(box.contents("Tool.app/Contents/MacOS/tool") == "bin")
        #expect(box.contents("Notes.rtfd/TXT.rtf") == "rtf")
        #expect(Set(report.moved.map(\.kind)) == [.package])
        #expect(box.trashNames() == ["a"])
    }

    @Test func symlinksMoveAsLinksAndAreNeverFollowed() throws {
        let box = try Sandbox()
        guard try box.symlink("a/link-to-file", to: "../target.txt") else { return }  // no symlinks on this volume
        _ = try box.symlink("a/link-to-folder", to: "b")
        _ = try box.symlink("a/dangling", to: "/nonexistent/path")
        try box.file("a/b/inside.txt", "inside")

        let report = try box.flatten()

        #expect(box.names() == ["dangling", "inside.txt", "link-to-file", "link-to-folder"])
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: box.path("link-to-file")) == "../target.txt")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: box.path("link-to-folder")) == "b")
        #expect(report.moved.filter { $0.kind == .symlink }.count == 3)
        #expect(report.moved.filter { $0.kind == .file }.map(\.originalPath) == ["a/b/inside.txt"])
        #expect(box.trashNames() == ["a"])
    }

    @Test func specialFilesAreMovedToo() throws {
        let box = try Sandbox()
        try box.dir("a")
        guard mkfifo(box.path("a/pipe"), 0o644) == 0 else { return }  // not supported on this volume

        let report = try box.flatten()

        #expect(box.names() == ["pipe"])
        #expect(report.moved.first?.kind == .other)
    }

    @Test func appleDoubleFilesFollowTheirFile() throws {
        let box = try Sandbox()
        try box.file("photo.jpg", "root")
        try box.file("a/photo.jpg", "a")
        try box.file("a/._photo.jpg", "a-attributes")
        try box.file("a/._orphan", "orphan")  // its file is gone

        let report = try box.flatten()

        #expect(box.contents("photo-2.jpg") == "a")
        #expect(box.contents("._photo-2.jpg") == "a-attributes")
        let photo = try #require(report.moved.first { $0.originalPath == "a/photo.jpg" })
        #expect(photo.newName == "photo-2.jpg")
        #expect(photo.appleDoubleName == "._photo-2.jpg")
        // A "._" file whose file is gone is clutter: it stays in its folder and goes to the Trash with it.
        #expect(report.moved.map(\.originalPath) == ["a/photo.jpg"])
        #expect(!box.exists("._orphan"))
        #expect(FileSystemPrimitives.exists(box.trashPath + "/a/._orphan"))
        #expect(box.trashNames() == ["a"])
        #expect(report.problems.isEmpty)
    }

    /// A file and its "._" file move together or not at all: if the "._" file can't follow, the
    /// file goes back where it was.
    @Test func aFileStaysWhenItsMetadataFileCantFollowIt() throws {
        let box = try Sandbox()
        try box.file("a/photo.jpg", "photo")
        let metadata = try box.file("a/._photo.jpg", "attributes")
        guard !box.keepsMetadataInDotUnderscoreFiles else { return }  // there the system moves "._" files itself
        guard chflags(metadata, UInt32(UF_IMMUTABLE)) == 0 else { return }  // no file flags on this volume

        let report = try box.flatten()

        #expect(box.contents("a/photo.jpg") == "photo")
        #expect(box.contents("a/._photo.jpg") == "attributes")
        #expect(!box.exists("photo.jpg"))
        #expect(!box.exists("._photo.jpg"))
        #expect(report.moved.isEmpty)
        let problem = try #require(report.problems.first { $0.stage == .move })
        #expect(problem.path == "a/photo.jpg")
        #expect(problem.message.contains("“._”"))
        #expect(box.trashNames().isEmpty)
    }

    /// A "._" file whose file moved without it counts as content, so its folder stays.
    @Test func aStrandedMetadataFileKeepsItsFolder() throws {
        let box = try Sandbox()
        try box.file("a/._photo.jpg", "attributes")
        try box.dir("b")
        guard case .success(let root) = FileSystemPrimitives.openRoot(box.rootPath) else {
            Issue.record("can't open the sandbox")
            return
        }
        defer { close(root) }
        guard case .success(let rootStat) = FileSystemPrimitives.fstatEntry(root) else {
            Issue.record("can't stat the sandbox")
            return
        }
        let finder = EmptyFolderFinder(
            rootPath: box.rootPath, root: root, rootDevice: rootStat.device, options: FlattenOptions(), keep: ["a/._photo.jpg"])

        #expect(finder.findEmptyTrees().trees.map(\.relativePath) == ["b"])
        let leftovers = finder.leftoverProblems(subfolders: ["a", "b"], removed: ["b"])
        #expect(leftovers.map(\.path) == ["a"])
        #expect(leftovers.first?.message.contains("._photo.jpg") == true)
    }

    /// When a folder goes to the Trash, so does its "._" file beside it, which would otherwise
    /// belong to nothing.
    @Test func aFoldersMetadataFileGoesToTheTrashWithIt() throws {
        let box = try Sandbox()
        try box.file("a/file.txt", "f")
        try box.file("._a", "a-attributes")  // in the folder being flattened, beside "a"

        let report = try box.flatten()

        #expect(box.contents("file.txt") == "f")
        #expect(!box.exists("._a"))
        // Read the folder directly: Foundation hides a "._" file whose partner is beside it.
        #expect(try FileSystemPrimitives.listDirectory(box.trashPath).get().sorted() == ["._a", "a"])
        #expect(report.problems.isEmpty)
    }

    @Test func appleDoubleFilesOfSubfoldersCountAsFolderMetadata() throws {
        let box = try Sandbox()
        try box.file("a/b/file.txt", "f")
        try box.file("a/._b", "b-attributes")
        try box.file("a/c/._.DS_Store", "ds-attributes")

        let report = try box.flatten()

        #expect(box.names() == ["file.txt"])
        #expect(FileSystemPrimitives.exists(box.trashPath + "/a/._b"))
        #expect(report.problems.isEmpty)
    }

    /// A name counts as taken while its "._" partner is there: on exFAT/FAT disks the system would
    /// replace or delete that "._" file, and on any disk it would pair a file with a stranger's
    /// metadata.
    @Test func namesWhoseMetadataFileIsTakenAreNumbered() throws {
        let box = try Sandbox()
        try box.file("._photo.jpg", "root orphan")  // a deleted photo's metadata, in the folder itself
        try box.file("notes.txt", "root notes")
        try box.file("a/photo.jpg", "a")
        // Only a "._" file is metadata; a link with such a name is an item of its own, and the
        // same rule works the other way round for it.
        let linked = try box.symlink("b/._notes.txt", to: "elsewhere")

        let report = try box.flatten()

        #expect(box.contents("._photo.jpg") == "root orphan")
        #expect(box.contents("photo-2.jpg") == "a")
        #expect(!box.exists("photo.jpg"))
        #expect(box.contents("notes.txt") == "root notes")
        if linked && box.keepsMetadataInDotUnderscoreFiles {
            // There such names are the system's, so the link stays where it is.
            #expect(report.problems.contains { $0.path == "b/._notes.txt" && $0.stage == .scan })
            #expect(box.exists("b/._notes.txt"))
            #expect(!box.exists("._notes-2.txt"))
        } else {
            if linked {
                #expect(report.moved.contains { $0.originalPath == "b/._notes.txt" && $0.newName == "._notes-2.txt" })
            }
            #expect(report.problems.isEmpty)
        }
    }

    /// A "._" file whose photo is gone stays with its folder, so a photo of that name arriving
    /// from elsewhere keeps its name and its own "._" file.
    @Test func anOrphanMetadataFileDoesntTakeAName() throws {
        let box = try Sandbox()
        try box.file("a/._IMG_0001.JPG", "orphan")  // its photo is gone
        try box.file("b/IMG_0001.JPG", "photo")
        try box.file("b/._IMG_0001.JPG", "photo attributes")

        let report = try box.flatten()

        #expect(box.contents("IMG_0001.JPG") == "photo")
        #expect(box.contents("._IMG_0001.JPG") == "photo attributes")
        let photo = try #require(report.moved.first { $0.originalPath == "b/IMG_0001.JPG" })
        #expect(photo.newName == "IMG_0001.JPG")
        #expect(photo.appleDoubleName == "._IMG_0001.JPG")
        #expect(report.moved.count == 1)
        #expect(FileManager.default.contents(atPath: box.trashPath + "/a/._IMG_0001.JPG") == Data("orphan".utf8))
        #expect(report.problems.isEmpty)
    }

    /// exFAT and FAT disks can't refuse to replace an item when renaming, so there a name is first
    /// claimed with a placeholder. This runs that path on any disk.
    @Test func reservingANameNeverReplacesAnything() throws {
        let box = try Sandbox()
        try box.file("a/one.txt", "one")
        try box.file("a/two.txt", "two")
        let locked = try box.file("a/locked.txt", "locked")
        try box.file("taken.txt", "already here")
        try box.dir("a/Bundle.app/Contents")
        let folder = open(box.path("a"), O_RDONLY | O_DIRECTORY)
        let root = open(box.rootPath, O_RDONLY | O_DIRECTORY)
        defer { close(folder); close(root) }

        #expect(FileSystemPrimitives.renameOntoReservedName("one.txt", in: folder, to: "one.txt", in: root) == .moved)
        #expect(box.contents("one.txt") == "one")
        #expect(FileSystemPrimitives.renameOntoReservedName("two.txt", in: folder, to: "taken.txt", in: root) == .destinationExists)
        #expect(box.contents("taken.txt") == "already here")
        #expect(box.contents("a/two.txt") == "two")
        #expect(FileSystemPrimitives.renameOntoReservedName("Bundle.app", in: folder, to: "Bundle.app", in: root) == .moved)
        #expect(box.exists("Bundle.app/Contents"))
        guard chflags(locked, UInt32(UF_IMMUTABLE)) == 0 else { return }  // no file flags on this volume
        guard case .failed = FileSystemPrimitives.renameOntoReservedName("locked.txt", in: folder, to: "locked.txt", in: root) else {
            Issue.record("moved a locked file")
            return
        }
        #expect(!box.exists("locked.txt"))  // the placeholder is gone again
        #expect(box.contents("a/locked.txt") == "locked")
    }

    /// Finder keeps a folder's localized names in its ".localized" folder.
    @Test func theFoldersOwnLocalizedNamesStayWithIt() throws {
        let box = try Sandbox()
        try box.file(".localized/en.strings", "\"X\" = \"Holiday\";")
        try box.file("a/b.txt", "b")

        let report = try box.flatten()

        #expect(box.names().filter { !$0.hasPrefix("._") } == [".localized", "b.txt"])
        #expect(box.names(".localized").filter { !$0.hasPrefix("._") } == ["en.strings"])
        #expect(box.trashNames() == ["a"])
        #expect(report.problems.isEmpty)
    }

    /// Without search permission the folder's items can be listed but not inspected or moved.
    @Test func aFolderThatCanBeListedButNotOpenedIsUnreadable() throws {
        let box = try Sandbox()
        try box.file("a/b.txt", "b")
        chmod(box.rootPath, 0o644)
        defer { chmod(box.rootPath, 0o755) }
        guard case .failure = FileSystemPrimitives.lstatEntry(box.path("a")) else { return }  // permissions ignored

        #expect(throws: FlattenError.self) { try box.plan() }
    }

    // MARK: - Removing folders safely

    @Test func nestedEmptyFoldersGoToTheTrashAsOneItem() throws {
        let box = try Sandbox()
        try box.dir("a/b/c")
        try box.dir("a/d")

        let report = try box.flatten()

        #expect(box.names().isEmpty)
        #expect(box.trashNames() == ["a"])
        #expect(report.removedFolders.map(\.path) == ["a", "a/b", "a/b/c", "a/d"])
        #expect(report.removedFolders.first?.trashURL != nil)
        #expect(report.removedFolders.dropFirst().allSatisfy { $0.trashURL == nil && $0.trashedWith == "a" })
    }

    @Test func lockedFilesStayAndKeepTheirFolder() throws {
        let box = try Sandbox()
        let locked = try box.file("a/locked.txt", "locked")
        try box.file("a/b/free.txt", "free")
        try box.file("c/other.txt", "other")
        guard chflags(locked, UInt32(UF_IMMUTABLE)) == 0 else { return }  // no file flags on this volume

        let report = try box.flatten()

        #expect(box.names() == ["a", "free.txt", "other.txt"])
        #expect(box.names("a") == ["locked.txt"])
        #expect(box.trashNames() == ["b", "c"])
        #expect(Set(report.removedFolders.map(\.path)) == ["a/b", "c"])
        #expect(report.problems.contains { $0.path == "a/locked.txt" && $0.stage == .move })
        #expect(report.problems.contains { $0.path == "a" && $0.stage == .leftover })
    }

    @Test func unreadableFoldersAreLeftAlone() throws {
        let box = try Sandbox()
        try box.file("a/ok.txt", "ok")
        try box.file("a/secret/hidden.txt", "s")
        let secret = box.path("a/secret")
        chmod(secret, 0)
        defer { chmod(secret, 0o755) }
        if let dir = opendir(secret) {  // running as root, or a volume without permissions
            closedir(dir)
            return
        }

        let report = try box.flatten()
        chmod(secret, 0o755)

        #expect(box.names() == ["a", "ok.txt"])
        #expect(box.exists("a/secret/hidden.txt"))
        #expect(report.problems.contains { $0.path == "a/secret" && $0.stage == .scan })
        #expect(box.trashNames().isEmpty)
    }

    @Test func aFolderThatGainsContentIsNotTrashed() throws {
        let box = try Sandbox()
        try box.dir("a/b")
        guard case .success(let root) = FileSystemPrimitives.openRoot(box.rootPath) else {
            Issue.record("can't open the sandbox")
            return
        }
        defer { close(root) }
        guard case .success(let rootStat) = FileSystemPrimitives.fstatEntry(root) else {
            Issue.record("can't stat the sandbox")
            return
        }
        let finder = EmptyFolderFinder(rootPath: box.rootPath, root: root, rootDevice: rootStat.device, options: FlattenOptions())
        let found = finder.findEmptyTrees()
        #expect(found.trees.map(\.relativePath) == ["a"])
        #expect(found.trees.first?.directories == ["a", "a/b"])

        try box.file("a/b/arrived-late.txt", "late")  // appears between the first and the final check
        let result = FlattenExecutor(trasher: FakeTrasher(folder: box.trash))
            .trash(found.trees[0], finder: finder, chain: FolderChain(root: root), folderIDs: found.folderIDs)

        guard case .failure(let problem) = result else {
            Issue.record("trashed a folder that wasn't empty")
            return
        }
        #expect(problem.stage == .trash)
        #expect(problem.message.contains("no longer empty"))
        #expect(box.exists("a/b/arrived-late.txt"))
        #expect(box.trashNames().isEmpty)
    }

    /// A folder that is gone by the final check is reported as such, not as "no longer empty".
    @Test func aFolderThatVanishesBeforeTheFinalCheckIsReportedAsGone() throws {
        let box = try Sandbox()
        try box.file("a/b.txt", "b")
        let plan = try box.plan()
        var stages: [String] = []

        let report = FlattenExecutor(trasher: FakeTrasher(folder: box.trash)).run(plan, progress: { update in
            if update.stage == .removingFolders {
                stages.append(update.currentItem)
                if update.currentItem == "a" { try? FileManager.default.removeItem(atPath: box.path("a")) }
            }
        })

        // The stage changes before the search for empty folders, so Stop can go away at once.
        #expect(stages == ["", "a"])
        let problem = try #require(report.problems.first)
        #expect(problem.path == "a")
        #expect(problem.stage == .trash)
        #expect(problem.message.contains(POSIXFailure(code: ENOENT).description))
        #expect(report.problems.count == 1)
        #expect(report.removedFolders.isEmpty)
    }

    // MARK: - Running

    @Test func aFolderWithoutSubfoldersHasNothingToDo() throws {
        let box = try Sandbox()
        try box.file("one.txt")
        try box.file(".hidden")
        try box.file("Root.app/Contents/Info.plist")
        #expect(try box.plan().hasNothingToDo)
    }

    @Test func stoppingLeavesTheRestAndRemovesNoFolders() throws {
        let box = try Sandbox()
        for i in 1...10 { try box.file("a/file\(i).txt", "\(i)") }
        let plan = try box.plan()
        var checks = 0

        let report = box.run(plan) {
            checks += 1
            return checks > 3
        }

        #expect(report.stoppedEarly)
        #expect(report.moved.count == 3)
        #expect(box.names("a").count == 7)
        #expect(box.trashNames().isEmpty)
        #expect(report.problems.contains { $0.stage == .stopped })
    }

    @Test func scanningCanBeCancelled() throws {
        let box = try Sandbox()
        try box.file("a/file.txt")
        #expect(throws: CancellationError.self) {
            try FlattenPlanner().makePlan(for: box.root, isCancelled: { true })
        }
    }

    @Test func handlesThousandsOfFiles() throws {
        let box = try Sandbox()
        for folder in 0..<100 {
            for file in 0..<30 {
                try box.file("folder\(folder)/sub/IMG_\(file).jpg", "\(folder)-\(file)")
            }
        }

        let report = try box.flatten()

        #expect(report.moved.count == 3000)
        #expect(report.renamedCount == 2970)
        #expect(report.removedFolders.count == 200)
        #expect(box.trashNames().count == 100)
        let names = box.names()
        #expect(names.count == 3000)
        #expect(Set(names.compactMap { box.contents($0) }).count == 3000)
        #expect(report.problems.isEmpty)
    }
}
