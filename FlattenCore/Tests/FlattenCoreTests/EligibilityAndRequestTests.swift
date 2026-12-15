import Darwin
import Foundation
import Testing
@testable import FlattenCore

@Suite struct EligibilityTests {
    @Test func ordinaryFoldersAreEligible() throws {
        let box = try Sandbox()
        try box.dir("a")
        #expect(FolderEligibility.check(URL(fileURLWithPath: box.path("a"), isDirectory: true)) == .eligible)
    }

    @Test func filesLinksAndPackagesAreNot() throws {
        let box = try Sandbox()
        try box.file("file.txt")
        try box.file("Thing.app/Contents/Info.plist")
        try box.dir("real")
        let hasLinks = try box.symlink("link", to: "real")
        for name in ["file.txt", "Thing.app"] + (hasLinks ? ["link"] : []) {
            #expect(FolderEligibility.check(URL(fileURLWithPath: box.path(name))) != .eligible, "\(name)")
        }
    }

    @Test(arguments: [
        "/", "/Users", "/System", "/System/Library", "/Applications", "/Applications/Utilities", "/Library",
        "/Library/Fonts", "/private/var", "/Volumes", "/usr/share", "/Users/Shared",
    ])
    func systemLocationsAreRefused(path: String) {
        #expect(FolderEligibility.check(URL(fileURLWithPath: path, isDirectory: true)) != .eligible)
    }

    /// "/Users/.." is the startup disk itself: the checks go by where a path leads, not how it's written.
    @Test(arguments: ["/Users/..", "/System/..", "/usr/..", "/Users/./.."])
    func pathsThroughDotDotAreJudgedByWhereTheyLead(path: String) {
        #expect(FolderEligibility.check(URL(fileURLWithPath: path, isDirectory: true)) != .eligible)
    }

    @Test func anOrdinaryFolderReachedThroughDotDotIsStillEligible() throws {
        let box = try Sandbox()
        try box.dir("a/b")
        #expect(FolderEligibility.check(URL(fileURLWithPath: box.path("a/b/.."), isDirectory: true)) == .eligible)
    }

    @Test func homeAndAccountFoldersAreRefused() {
        let home = FolderEligibility.realHomeDirectory()
        for path in [home, home + "/Library", home + "/Documents", home + "/Downloads", home + "/Desktop"] {
            #expect(FolderEligibility.check(URL(fileURLWithPath: path, isDirectory: true)) != .eligible, "\(path)")
        }
    }

    @Test func packageExtensionsAreRecognized() {
        for ext in ["app", "rtfd", "photoslibrary", "bundle", "xcodeproj"] {
            #expect(FolderEligibility.isPackageExtension(ext), "\(ext)")
        }
        for ext in ["", "txt", "jpg", "noSuchExtensionAnywhere", "d"] {
            #expect(!FolderEligibility.isPackageExtension(ext), "\(ext)")
        }
    }

    @Test func protectedLocationRules() {
        let home = "/Users/someone"
        func reason(_ path: String) -> String? { FolderEligibility.protectedLocationReason(path, home: home) }
        #expect(reason(home) != nil)
        #expect(reason("/Users") != nil)
        #expect(reason(home + "/.Trash/old stuff") != nil)
        #expect(reason("/Volumes/Card/.Trashes") != nil)
        #expect(reason("/Volumes/Card/.Trashes/501/old stuff") != nil)
        #expect(reason("/.Trashes/501") != nil)
        #expect(reason("/Library/Application Support") != nil)

        // The top three levels of the startup disk; other disks keep only their top level.
        for path in [home + "/Documents", home + "/Downloads", "/Users/Shared/Work", "/private/tmp/work", "/opt/homebrew"] {
            #expect(reason(path) != nil, "\(path)")
        }
        for path in [home + "/Documents/Photos", "/Users/Shared/Work/Trip", "/private/tmp/work/a",
                     "/Volumes/Card/DCIM", "/Volumes/Card/DCIM/100CANON"] {
            #expect(reason(path) == nil, "\(path)")
        }

        // Applications folders, and everything inside them.
        for path in ["/Applications/Utilities", "/Applications/Some Suite/Plugins", home + "/Applications",
                     home + "/Applications/Chrome Apps.localized"] {
            #expect(reason(path) != nil, "\(path)")
        }

        // The Library folder, apart from what's inside iCloud Drive and cloud storage drives.
        let library = home + "/Library"
        for path in [library, library + "/Application Support", library + "/Application Support/Some App/Cache",
                     library + "/Containers/com.example/Data/Documents", library + "/CloudStorage",
                     library + "/CloudStorage/Dropbox", library + "/Mobile Documents",
                     library + "/Mobile Documents/com~apple~CloudDocs",
                     library + "/Mobile Documents/com~apple~CloudDocs/Documents",
                     library + "/Mobile Documents/com~apple~CloudDocs/Desktop",
                     library + "/Mobile Documents/com~apple~Pages",
                     library + "/Mobile Documents/com~apple~Pages/Documents",
                     library + "/Mobile Documents/com~apple~Pages/Data"] {
            #expect(reason(path) != nil, "\(path)")
        }
        for path in [library + "/CloudStorage/Dropbox/Photos",
                     library + "/Mobile Documents/com~apple~CloudDocs/Trip",
                     library + "/Mobile Documents/com~apple~CloudDocs/Documents/Taxes",
                     library + "/Mobile Documents/com~apple~Pages/Documents/Drafts"] {
            #expect(reason(path) == nil, "\(path)")
        }
    }

    @Test func foldersInsidePackagesAreRefused() throws {
        let box = try Sandbox()
        try box.dir("Thing.app/Contents/Resources")
        try box.dir("Plain/Inner")
        for rel in ["Thing.app/Contents", "Thing.app/Contents/Resources"] {
            let url = URL(fileURLWithPath: box.path(rel), isDirectory: true)
            #expect(FolderEligibility.check(url) != .eligible, "\(rel)")
            #expect(FolderEligibility.check(url, lenient: true) != .eligible, "\(rel)")
        }
        #expect(FolderEligibility.check(URL(fileURLWithPath: box.path("Plain/Inner"), isDirectory: true)) == .eligible)
    }

    @Test func lenientModeTrustsTheURLWhenMetadataIsUnreadable() throws {
        let box = try Sandbox()
        try box.dir("locked/inner")
        let locked = box.path("locked")
        chmod(locked, 0)
        defer { chmod(locked, 0o755) }
        guard case .failure = FileSystemPrimitives.lstatEntry(box.path("locked/inner")) else { return }  // root, or no permissions

        let inner = URL(fileURLWithPath: box.path("locked/inner"), isDirectory: true)
        #expect(FolderEligibility.check(inner, lenient: true) == .eligible)
        #expect(FolderEligibility.check(inner) != .eligible)
        let package = URL(fileURLWithPath: box.path("locked/Thing.app"), isDirectory: true)
        #expect(FolderEligibility.check(package, lenient: true) != .eligible)
        let file = URL(fileURLWithPath: box.path("locked/file.txt"), isDirectory: false)
        #expect(FolderEligibility.check(file, lenient: true) != .eligible)
    }
}

@Suite struct RequestTests {
    @Test(arguments: [
        "/Users/me/Photos",
        "/Users/me/My Folder",
        "/Users/me/a&b=c+d#e?f%20g",
        "/Users/me/Résumé 日本語 🎉",
        "/Volumes/Card/DCIM",
        "/tmp/line\nbreak",
        "/Users/me/semi;colon,comma'quote\"",
    ])
    func roundTrips(path: String) throws {
        let url = try #require(FlattenRequest.url(for: URL(fileURLWithPath: path, isDirectory: true)))
        #expect(url.scheme == "flattenfolder")
        let folder = try #require(FlattenRequest.folder(from: url))
        #expect(PathUtilities.cleanPath(folder) == path)
    }

    @Test(arguments: [
        "https://flatten?path=/Users/me",
        "flattenfolder://delete?path=/Users/me",
        "flattenfolder://flatten?path=relative/path",
        "flattenfolder://flatten",
        "flattenfolder://flatten?other=/Users/me",
        // A NUL cuts the path short in system calls; "." and ".." make it lead somewhere else.
        "flattenfolder://flatten?path=/Users/me/Desktop%00/x",
        "flattenfolder://flatten?path=/Volumes/Backup/.",
        "flattenfolder://flatten?path=/Volumes/Backup/DCIM/..",
        "flattenfolder://flatten?path=/Users/../Users/me",
        "flattenfolder://flatten?path=/Users/me/./Photos",
    ])
    func rejectsMalformedRequests(string: String) throws {
        let url = try #require(URL(string: string))
        #expect(FlattenRequest.folder(from: url) == nil)
    }
}
