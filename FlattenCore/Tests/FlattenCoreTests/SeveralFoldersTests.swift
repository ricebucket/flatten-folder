import Foundation
import Testing
@testable import FlattenCore

/// Several folders chosen at once.
@Suite struct SeveralFoldersTests {
    @Test func aFolderInsideAnotherChosenOneIsFlattenedWithIt() throws {
        let box = try Sandbox()
        try box.file("A/top.txt")
        try box.file("A/B/middle.txt")
        try box.file("A/B/C/D/deep.txt")  // C has a subfolder of its own, so it could be flattened alone
        try box.file("AB/D/other.txt")  // its name starts like "A", but it isn't inside A
        let a = try plan(box, "A")
        let b = try plan(box, "A/B")
        let c = try plan(box, "A/B/C")
        let ab = try plan(box, "AB")

        // Choosing A and A/B/C together means flattening A, whichever comes first.
        #expect(roots(FlattenPlan.withoutOverlaps([a, c])) == [a.rootPath])
        #expect(roots(FlattenPlan.withoutOverlaps([c, a])) == [a.rootPath])
        #expect(roots(FlattenPlan.withoutOverlaps([c, b])) == [b.rootPath])
        #expect(roots(FlattenPlan.withoutOverlaps([a, ab, c, b])) == [a.rootPath, ab.rootPath])
        // The same folder twice is flattened once; a folder on its own stays.
        #expect(roots(FlattenPlan.withoutOverlaps([a, a])) == [a.rootPath])
        #expect(roots(FlattenPlan.withoutOverlaps([c])) == [c.rootPath])

        // Flattening A takes care of C.
        let report = box.run(a)
        #expect(report.problems.isEmpty, "\(report.problems)")
        #expect(box.exists("A/deep.txt") && box.exists("A/middle.txt") && box.exists("A/top.txt"))
        #expect(!box.exists("A/B"))
    }

    @Test func aFolderOnAnotherBranchIsKept() throws {
        let box = try Sandbox()
        try box.file("A/B/one.txt")
        try box.file("A/C/D/two.txt")
        let b = try plan(box, "A/B")
        let d = try plan(box, "A/C/D")
        #expect(roots(FlattenPlan.withoutOverlaps([b, d])) == [b.rootPath, d.rootPath])
    }

    /// Thousands of folders at once, and folders below another chosen one that its scan didn't
    /// open up (on another disk, say), which flattening it leaves alone.
    @Test func overlapsAmongManyFolders() {
        func plan(_ root: String, _ subfolders: [String] = []) -> FlattenPlan {
            FlattenPlan(rootPath: root, rootDevice: 1, rootID: FileID(device: 1, inode: 1), folderIDs: [:],
                        moves: [], subfolders: subfolders, problems: [])
        }
        let many = (0..<3000).map { plan("/x/Many/F\($0)", ["Sub", "Sub/Deeper"]) }
        let plans = [plan("/x/A/B/C"), plan("/x/A", ["B", "B/C"]), plan("/x/AB"), plan("/x/A/Disk/Inner"), plan("/x/A")]
            + many + [plan("/x/Many/F7/Sub/Deeper"), plan("/x/Many/F2999")]
        let kept = roots(FlattenPlan.withoutOverlaps(plans))
        #expect(kept == ["/x/A", "/x/AB", "/x/A/Disk/Inner"] + roots(many))
    }

    private func plan(_ box: Sandbox, _ rel: String) throws -> FlattenPlan {
        try FlattenPlanner().makePlan(for: URL(fileURLWithPath: box.path(rel), isDirectory: true))
    }

    private func roots(_ plans: [FlattenPlan]) -> [String] { plans.map(\.rootPath) }
}
