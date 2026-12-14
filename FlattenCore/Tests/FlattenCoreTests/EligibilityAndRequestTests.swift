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
        "/", "/Users", "/System", "/System/Library", "/Applications", "/Library", "/Library/Fonts",
        "/private/var", "/Volumes", "/usr/share",
    ])
    func systemLocationsAreRefused(path: String) {
        #expect(FolderEligibility.check(URL(fileURLWithPath: path, isDirectory: true)) != .eligible)
    }

    @Test func homeAndAccountFoldersAreRefused() {
        let home = FolderEligibility.realHomeDirectory()
        for path in [home, home + "/Library"] {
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
        #expect(reason(home + "/Library") != nil)
        #expect(reason(home + "/Library/CloudStorage/Dropbox") != nil)
        #expect(reason(home + "/Library/Mobile Documents/com~apple~CloudDocs") != nil)
        #expect(reason(home + "/.Trash/old stuff") != nil)
        #expect(reason("/Library/Application Support") != nil)
        #expect(reason(home + "/Documents") == nil)
        #expect(reason(home + "/Documents/Photos") == nil)
        #expect(reason(home + "/Library/CloudStorage/Dropbox/Photos") == nil)
        #expect(reason(home + "/Library/Mobile Documents/com~apple~CloudDocs/Trip") == nil)
        #expect(reason("/Volumes/Card/DCIM") == nil)
        #expect(reason("/private/tmp/work") == nil)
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
    ])
    func rejectsMalformedRequests(string: String) throws {
        let url = try #require(URL(string: string))
        #expect(FlattenRequest.folder(from: url) == nil)
    }
}
