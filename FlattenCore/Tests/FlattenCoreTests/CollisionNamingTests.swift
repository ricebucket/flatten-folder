import Testing
@testable import FlattenCore

@Suite struct CollisionNamingTests {
    @Test(arguments: [
        ("photo.jpg", 2, "photo-2.jpg"),
        ("photo.jpg", 13, "photo-13.jpg"),
        ("IMG_0001.JPG", 2, "IMG_0001-2.JPG"),
        ("photo-2.jpg", 2, "photo-2-2.jpg"),
        ("README", 2, "README-2"),
        (".env", 2, ".env-2"),
        (".config.json", 2, ".config-2.json"),
        ("archive.tar.gz", 2, "archive-2.tar.gz"),
        ("backup.TAR.BZ2", 3, "backup-3.TAR.BZ2"),
        ("v1.2 notes", 2, "v1.2 notes-2"),
        ("Report v1.2", 2, "Report v1.2-2"),
        ("file.", 2, "file.-2"),
        ("data.001", 2, "data.001-2"),
        ("Résumé.pages", 2, "Résumé-2.pages"),
        ("Icon\r", 2, "Icon\r-2"),
    ])
    func names(original: String, number: Int, expected: String) {
        #expect(CollisionNaming.name(original, number: number) == expected)
    }

    @Test func longNamesAreShortenedToFit() {
        let original = String(repeating: "a", count: 251) + ".txt"  // 255 bytes
        let renamed = CollisionNaming.name(original, number: 2)
        #expect(renamed.utf8.count == 255)
        #expect(renamed.hasSuffix("a-2.txt"))
    }

    @Test func shorteningNeverSplitsACharacter() {
        let original = String(repeating: "é", count: 125) + ".txt"  // 254 bytes
        let renamed = CollisionNaming.name(original, number: 2)
        #expect(renamed == String(repeating: "é", count: 124) + "-2.txt")
        #expect(renamed.utf8.count == 254)
    }
}
