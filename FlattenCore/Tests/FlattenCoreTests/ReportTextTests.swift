import Darwin
import Foundation
import Testing
@testable import FlattenCore

/// The saved report is written for people, yet a script must be able to find every item in it
/// exactly, whatever its name and whatever the app's language.
@Suite struct ReportTextTests {
    /// Names that could be misread in a report, and other awkward ones.
    static let awkwardNames = [
        "a → b.txt",
        "c  →  d.txt    [renamed: “d.txt” was taken]",
        " leading space.txt",
        "trailing space.txt ",
        "two  spaces.txt",
        "quote \" and backslash \\.txt",
        "curly “quotes”.txt",
        "line\nbreak.txt",
        "carriage\rreturn.txt",
        "tab\tseparated.txt",
        "bell\u{07}.txt",
        "line\u{2028}separator.txt",
        "right-to-left \u{202E}txt.exe",
        "no-break\u{00A0}space.txt",
        "colon:shows as a slash in Finder.txt",
        "em — dash.txt",
        "\u{301}starts with a combining accent.txt",
        "🙂 emoji.txt",
        "日本語.txt",
    ]

    @Test func everyNameReadsBackExactlyInEitherLanguage() throws {
        let box = try Sandbox()
        let folders = ["Folder → A", "Folder \"B\"\nline two"]
        var created: [String] = []  // the files the volume accepted, as relative paths
        for folder in folders {
            for name in Self.awkwardNames where makeFile(box.rootPath, folder + "/" + name) {
                created.append(folder + "/" + name)
            }
        }
        // The same name composed in one folder and decomposed in the other, and a folder named
        // like the old report's "(none)".
        for path in ["Folder → A/caf\u{E9}.txt", "Folder \"B\"\nline two/cafe\u{301}.txt", "(none)/x.txt"]
        where makeFile(box.rootPath, path) {
            created.append(path)
        }
        box.removeAutomaticMetadataFiles()
        // The names as the volume spells them (HFS+ stores "é" decomposed), and the path each file
        // was created as, which is also what it holds.
        let onDisk = created.map { onDiskPath(box.rootPath, $0) ?? $0 }
        let createdAs = Dictionary(uniqueKeysWithValues: zip(onDisk.map { Data($0.utf8) }, created))
        // "._" files carry a file's metadata on exFAT disks, and travel with their file.
        let metadataFiles = ["Folder → A/a → b.txt": "Folder → A/._a → b.txt",
                             "Folder → A/\u{301}starts with a combining accent.txt": "Folder → A/._\u{301}starts with a combining accent.txt"]
        for (file, metadataFile) in metadataFiles {
            try #require(created.contains(file))
            try #require(makeFile(box.rootPath, metadataFile))
        }

        let report = try inEnglish { try box.flatten() }
        #expect(report.problems.isEmpty, "\(report.problems)")
        let english = try inEnglish { report.plainText() }
        let chinese = try inChinese { report.plainText() }
        let read = try ReadReport(english, folderLabel: "Folder: ")

        // Every name in the report is exactly a name on disk.
        #expect(same(read.folder, box.rootPath))
        #expect(read.moved.count == created.count)
        #expect(Set(read.moved.map { Data($0.from.utf8) }) == Set(onDisk.map { Data($0.utf8) }))
        let namesNow = try FileSystemPrimitives.listDirectory(box.rootPath).get()
        for item in read.moved {
            let from = createdAs[Data(item.from.utf8)]
            #expect(namesNow.contains { same($0, item.to) }, "not on disk: \(item.to.debugDescription)")
            #expect(same(readFile(box.rootPath + "/" + item.to), from), "\(item.to.debugDescription) isn't what was at \(item.from.debugDescription)")
            // Anything after the names is a note for people, set off by four spaces.
            var notes = ""
            let oldName = PathUtilities.lastComponent(item.from)
            if !same(oldName, item.to) {
                notes += "    [renamed: \(ReportQuoting.inline(oldName)) was taken]"
            }
            if let from, metadataFiles[from] != nil {
                notes += "    (with its metadata file \(ReportQuoting.inline("._" + item.to)))"
            }
            #expect(same(item.notes, notes), "\(item.from.debugDescription): \(item.notes.debugDescription)")
        }
        for (file, metadataFile) in metadataFiles {
            let item = try #require(read.moved.first { same(createdAs[Data($0.from.utf8)], file) })
            #expect(same(readFile(box.rootPath + "/._" + item.to), metadataFile))
        }
        #expect(Set(read.trashed.map { Data($0.utf8) }) == Set((folders + ["(none)"]).map { Data($0.utf8) }))
        #expect(read.problems.isEmpty)

        // Each item is one line: nothing in a name breaks a line or reorders it.
        #expect(english.unicodeScalars.allSatisfy { $0 == "\n" || !ReportQuoting.needsEscape($0) })
        #expect(english.split(separator: "\n").filter { $0.hasPrefix("  ") }.count == created.count + 3)
        #expect(english.split(separator: "\n").contains(#"Names in "straight quotes" have unusual characters, written as escapes: \" for ", \\ for \, \n for a line break, \r for a carriage return, \t for a tab, \uXXXX for character U+XXXX."#))

        // In Chinese only the words around the names change.
        let readChinese = try ReadReport(chinese, folderLabel: "文件夹：")
        #expect(same(readChinese.folder, read.folder))
        #expect(readChinese.moved.map { Data($0.from.utf8) + Data($0.to.utf8) } == read.moved.map { Data($0.from.utf8) + Data($0.to.utf8) })
        #expect(readChinese.trashed.map { Data($0.utf8) } == read.trashed.map { Data($0.utf8) })
        #expect(chinese.split(separator: "\n").contains(#"带"直引号"的名称含有特殊字符，以转义形式写出：\" 表示 "，\\ 表示 \，\n 表示换行，\r 表示回车，\t 表示制表符，\uXXXX 表示字符 U+XXXX。"#))
    }

    @Test func ordinaryNamesLookAsTheyAre() throws {
        let box = try Sandbox()
        try box.file("photo.jpg")
        try box.file("a/photo.jpg")
        try box.file("b/c/doc.txt")
        try box.dir("b/c/d")
        box.removeAutomaticMetadataFiles()

        let text = try inEnglish { try box.flatten().plainText() }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)

        #expect(lines[0] == "Flatten Folder report")
        #expect(lines[1] == "Folder: \(box.rootPath)")
        #expect(lines[2].hasPrefix("Date: "))
        #expect(Array(lines[3...]) == [
            "",
            "Moved 2 items into “X” (1 renamed):",
            "  a/photo.jpg  →  photo-2.jpg    [renamed: “photo.jpg” was taken]",
            "  b/c/doc.txt  →  doc.txt",
            "",
            "Moved 4 empty folders to the Trash:",
            "  a",
            "  b",
            "  b/c",
            "  b/c/d",
            "",
        ])
    }

    @Test func aStoppedRunSaysSoAtTheTop() throws {
        let box = try Sandbox()
        try box.file("a/one.txt")
        let plan = try box.plan()

        let english = try inEnglish { box.run(plan, isCancelled: { true }).plainText() }
        #expect(Array(english.split(separator: "\n", omittingEmptySubsequences: false)[3...]) == [
            "Stopped before finishing: 1 item was not moved, and no folders were removed.",
            "",
            "Nothing was moved into “X”.",
            "",
            "No folders were moved to the Trash.",
            "",
        ])

        let chinese = try inChinese { box.run(plan, isCancelled: { true }).plainText() }
        #expect(Array(chinese.split(separator: "\n", omittingEmptySubsequences: false)[3...]) == [
            "在完成前已停止：1 个项目未移动，也未移除任何文件夹。",
            "",
            "未将任何项目移入“X”。",
            "",
            "未将任何文件夹移到废纸篓。",
            "",
        ])
        #expect(box.exists("a/one.txt"))
    }

    @Test func readsNaturallyInChinese() throws {
        let box = try Sandbox()
        try box.file("photo.jpg")
        try box.file("a/photo.jpg")
        try box.file("b/c/doc.txt")
        try box.dir("locked → “x”")
        box.removeAutomaticMetadataFiles()
        chmod(box.path("locked → “x”"), 0)
        defer { chmod(box.path("locked → “x”"), 0o755) }
        // exFAT/FAT disks have no permissions: there the folder is simply an empty one.
        let isLocked: Bool
        if case .failure = FileSystemPrimitives.listDirectory(box.path("locked → “x”")) { isLocked = true } else { isLocked = false }

        let text = try inChinese { try box.flatten().plainText() }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)

        #expect(lines[0] == "展平文件夹报告")
        #expect(lines[1] == "文件夹：\(box.rootPath)")
        #expect(lines[2].hasPrefix("日期："))
        #expect(lines[3].hasPrefix("带\"直引号\"的名称"))
        let moved: [Substring] = [
            "",
            "已将 2 个项目移入“X”（1 个已重命名）：",
            "  a/photo.jpg  →  photo-2.jpg    [已重命名：“photo.jpg”已被占用]",
            "  b/c/doc.txt  →  doc.txt",
            "",
        ]
        let rest: [Substring] = isLocked ? [
            "已将 3 个空文件夹移到废纸篓：",
            "  a",
            "  b",
            "  b/c",
            "",
            "问题（1）：",
            "  \"locked → “x”\"  —  无法读取此文件夹（权限被拒绝），因此它及其内容会保留在原处。",
            "",
        ] : [
            "已将 4 个空文件夹移到废纸篓：",
            "  a",
            "  b",
            "  b/c",
            "  \"locked → “x”\"",
            "",
        ]
        #expect(Array(lines[4...]) == moved + rest)
    }

    @Test func severalFoldersMakeOneReport() throws {
        let one = try Sandbox()
        try one.file("photo.jpg")
        try one.file("a/photo.jpg")
        try one.file("b/c/doc.txt")
        try one.dir("b/c/d")
        one.removeAutomaticMetadataFiles()
        let two = try Sandbox()
        try two.file("d/e.txt")
        try two.file("f/g.txt")
        two.removeAutomaticMetadataFiles()
        let flattened = try inEnglish { [try one.flatten(), try two.flatten()] }
        let card = "/Volumes/Card/DCIM"

        let english = try inEnglish { FlattenReport.plainText(for: flattened + [FlattenReport.notStarted(rootPath: card)]) }
        let lines = english.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines[0] == "Flatten Folder report")
        #expect(lines[1].hasPrefix("Date: "))
        #expect(Array(lines[2...]) == [
            "",
            "Folder: \(one.rootPath)",
            "",
            "Moved 2 items into “X” (1 renamed):",
            "  a/photo.jpg  →  photo-2.jpg    [renamed: “photo.jpg” was taken]",
            "  b/c/doc.txt  →  doc.txt",
            "",
            "Moved 4 empty folders to the Trash:",
            "  a",
            "  b",
            "  b/c",
            "  b/c/d",
            "",
            "Folder: \(two.rootPath)",
            "",
            "Moved 2 items into “X” (0 renamed):",
            "  d/e.txt  →  e.txt",
            "  f/g.txt  →  g.txt",
            "",
            "Moved 2 empty folders to the Trash:",
            "  d",
            "  f",
            "",
            "Folder: \(card)",
            "Stopped before starting: nothing was moved, and no folders were removed.",
            "",
            "Nothing was moved into “DCIM”.",
            "",
            "No folders were moved to the Trash.",
            "",
        ])

        let chinese = try inChinese { FlattenReport.plainText(for: flattened + [FlattenReport.notStarted(rootPath: card)]) }
        let chineseLines = chinese.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(chineseLines[0] == "展平文件夹报告")
        #expect(chineseLines[1].hasPrefix("日期："))
        #expect(Array(chineseLines.suffix(7)) == [
            "文件夹：\(card)",
            "在开始前已停止：未移动任何项目，也未移除任何文件夹。",
            "",
            "未将任何项目移入“DCIM”。",
            "",
            "未将任何文件夹移到废纸篓。",
            "",
        ])

        // A script reads each folder's part exactly as it would read that folder's own report.
        for (text, label) in [(english, "Folder: "), (chinese, "文件夹：")] {
            let folders = try ReadReport.several(text, folderLabel: label)
            try #require(folders.count == 3)
            for (folder, report) in zip(folders, flattened) {
                let ownText = try label == "Folder: " ? inEnglish { report.plainText() } : inChinese { report.plainText() }
                let own = try ReadReport(ownText, folderLabel: label)
                #expect(same(folder.folder, own.folder))
                #expect(folder.wholeFolder.isEmpty)
                #expect(folder.moved.map { [$0.from, $0.to, $0.notes].map { Data($0.utf8) } }
                        == own.moved.map { [$0.from, $0.to, $0.notes].map { Data($0.utf8) } })
                #expect(folder.trashed.map { Data($0.utf8) } == own.trashed.map { Data($0.utf8) })
                #expect(folder.problems.isEmpty && own.problems.isEmpty)
            }
            #expect(same(folders[2].folder, card))
            #expect(folders[2].wholeFolder.count == 1)
            #expect(folders[2].moved.isEmpty && folders[2].trashed.isEmpty)
        }
    }

    @Test func severalFoldersExplainQuotesBeforeTheFirstFolder() throws {
        let text = try inEnglish {
            FlattenReport.plainText(for: [FlattenReport.notStarted(rootPath: "/Volumes/Card/a → b"),
                                          FlattenReport.notStarted(rootPath: "/Volumes/Card/c")])
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines[2].hasPrefix(#"Names in "straight quotes" have unusual characters"#))
        #expect(lines[3] == "")
        #expect(lines[4] == #"Folder: "/Volumes/Card/a → b""#)
        #expect(lines[7] == #"Nothing was moved into "a → b"."#)
        #expect(lines[11] == "Folder: /Volumes/Card/c")
    }

    @Test func quotesOnlyWhatCouldBeMisread() {
        for name in ["photo.jpg", "a/b/c.txt", "café 🙂 日本語", "Jim’s notes — final (2).txt", "one space",
                     "no-break\u{00A0}inside", "(none)", "[renamed: x was taken]",
                     "family 👨\u{200D}👩\u{200D}👧.jpg",  // joined by zero-width joiners
                     "flag 🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}.png",  // tag characters
                     "می\u{200C}خواهم.txt"] {  // a zero-width non-joiner, as Persian writes it
            #expect(same(ReportQuoting.field(name), name))
            #expect(same(ReportQuoting.inline(name), "“" + name + "”"))
        }

        let bs = "\\"  // a backslash
        #expect(ReportQuoting.field("a → b") == "\"a → b\"")
        #expect(ReportQuoting.field("say \"hi\"") == "\"say " + bs + "\"hi" + bs + "\"\"")
        #expect(ReportQuoting.field("back\\slash") == "\"back" + bs + bs + "slash\"")
        #expect(ReportQuoting.field("“curly”") == "\"“curly”\"")
        #expect(ReportQuoting.field("two  spaces") == "\"two  spaces\"")
        #expect(ReportQuoting.field(" leading") == "\" leading\"")
        #expect(ReportQuoting.field("trailing ") == "\"trailing \"")
        #expect(ReportQuoting.field("trailing\u{00A0}") == "\"trailing\u{00A0}\"")
        #expect(ReportQuoting.field("") == "\"\"")
        #expect(ReportQuoting.field("1\n2\r3\t4\u{07}5\u{7F}6\u{85}7")
                == "\"1" + bs + "n2" + bs + "r3" + bs + "t4" + bs + "u00075" + bs + "u007F6" + bs + "u00857\"")
        #expect(ReportQuoting.field("x\u{2028}y\u{202E}z") == "\"x" + bs + "u2028y" + bs + "u202Ez\"")
        // Invisible formatting characters: a name that looks like another is told apart.
        #expect(ReportQuoting.field("a\u{200B}.txt") == "\"a" + bs + "u200B.txt\"")
        #expect(ReportQuoting.field("\u{FEFF}a.txt") == "\"" + bs + "uFEFFa.txt\"")
        #expect(ReportQuoting.field("soft\u{00AD}hyphen") == "\"soft" + bs + "u00ADhyphen\"")
        #expect(ReportQuoting.field("word\u{2060}joiner") == "\"word" + bs + "u2060joiner\"")
        #expect(ReportQuoting.field("tag\u{E0001}") == "\"tag" + bs + "uDB40" + bs + "uDC01\"")
        #expect(ReportQuoting.inline("a → b") == "\"a → b\"")
        // Names are never normalized: "é" stays one character or two, as it was.
        #expect(same(ReportQuoting.field("cafe\u{301}"), "cafe\u{301}"))
        #expect(!same(ReportQuoting.field("cafe\u{301}"), "caf\u{E9}"))
        #expect(same(ReportQuoting.field("cafe\u{301} → x"), "\"cafe\u{301} → x\""))
    }
}

// MARK: - Reading a report back

/// A report read back by a script that knows only the rules in the README: items are indented two
/// spaces; a name is either quoted or runs up to two spaces in a row; "  →  " separates a moved
/// item's old path from its new name, "  —  " a problem's path from its message, and anything
/// after four more spaces is a note for people.
struct ReadReport {
    var folder = ""
    /// Lines about the folder as a whole, such as being stopped.
    var wholeFolder: [String] = []
    var moved: [(from: String, to: String, notes: String)] = []
    var trashed: [String] = []
    var problems: [(path: String, message: String)] = []

    private init() {}

    /// A report on one folder.
    init(_ text: String, folderLabel: String) throws {
        // Header, moved items, trashed folders and, if any, problems, with a blank line between.
        let sections = try Self.sections(of: text)
        try #require(sections.count == 3 || sections.count == 4, "\(sections.count) sections")
        try readFolderLine(try #require(sections[0].dropFirst().first), folderLabel: folderLabel)
        try readSections(sections.dropFirst())
    }

    /// A report on several folders: after the header, each folder's section starts with the folder
    /// label, followed by that folder's own sections, as in a report on one folder.
    static func several(_ text: String, folderLabel: String) throws -> [ReadReport] {
        let isFolderSection = { (section: ArraySlice<String>) in section.first?.hasPrefix(folderLabel) == true }
        var rest = try sections(of: text).dropFirst()
        try #require(rest.first.map(isFolderSection) == true, "the header is followed by a folder")
        var folders: [ReadReport] = []
        while let folderSection = rest.popFirst() {
            var folder = ReadReport()
            try folder.readFolderLine(try #require(folderSection.first), folderLabel: folderLabel)
            folder.wholeFolder = Array(folderSection.dropFirst())
            let own = rest.prefix { !isFolderSection($0) }
            try #require(own.count == 2 || own.count == 3, "\(own.count) sections for \(folder.folder.debugDescription)")
            try folder.readSections(own)
            rest = rest.dropFirst(own.count)
            folders.append(folder)
        }
        return folders
    }

    /// The text's lines split at blank lines.
    private static func sections(of text: String) throws -> [ArraySlice<String>] {
        let lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String(Substring($0)) }
        try #require(lines.last == "")  // the text ends with a line break
        return lines.dropLast().split(separator: "", omittingEmptySubsequences: false)
    }

    private mutating func readFolderLine(_ text: String, folderLabel: String) throws {
        var line = LineReader(text)
        try line.skip(folderLabel)
        folder = try line.name()
        try #require(line.atEnd)
    }

    /// Moved items, trashed folders and, if there are any, problems.
    private mutating func readSections(_ sections: some Collection<ArraySlice<String>>) throws {
        for (index, section) in sections.enumerated() {
            try #require(section.first.map { !$0.hasPrefix(" ") } == true, "a section starts with its heading")
            for text in section.dropFirst() {
                var line = LineReader(text)
                try line.skip("  ")
                let name = try line.name()
                switch index {
                case 0:
                    try line.skip("  →  ")
                    let to = try line.name()
                    try #require(line.atEnd || line.rest.hasPrefix("    "), "\(line.rest.debugDescription)")
                    moved.append((name, to, line.rest))
                case 1:
                    try #require(line.atEnd)
                    trashed.append(name)
                default:
                    try line.skip("  —  ")
                    problems.append((name, line.rest))
                }
            }
        }
    }
}

/// Reads a line by Unicode scalars: a name can start with a combining accent, which would merge
/// with the space or quote before it into one Swift `Character`.
struct LineReader {
    let scalars: [Unicode.Scalar]
    var position = 0

    init(_ line: String) { scalars = Array(line.unicodeScalars) }

    var atEnd: Bool { position == scalars.count }
    var rest: String { String(String.UnicodeScalarView(scalars[position...])) }

    mutating func skip(_ text: String) throws {
        let expected = Array(text.unicodeScalars)
        try #require(scalars[position...].starts(with: expected), "expected \(text.debugDescription) at \(rest.debugDescription)")
        position += expected.count
    }

    /// A name in straight double quotes, unescaped; otherwise everything up to two spaces in a row
    /// or the end of the line.
    mutating func name() throws -> String {
        var name = String.UnicodeScalarView()
        guard !atEnd, scalars[position] == "\"" else {
            while !atEnd && !(scalars[position] == " " && scalars[position...].dropFirst().first == " ") {
                name.append(scalars[position])
                position += 1
            }
            try #require(!name.isEmpty, "no name at \(rest.debugDescription)")
            return String(name)
        }
        position += 1
        while !atEnd {
            let scalar = scalars[position]
            position += 1
            switch scalar {
            case "\"":
                return String(name)
            case "\\":
                try #require(!atEnd)
                let escape = scalars[position]
                position += 1
                switch escape {
                case "\"", "\\": name.append(escape)
                case "n": name.append("\n")
                case "r": name.append("\r")
                case "t": name.append("\t")
                case "u":
                    let hex = String(String.UnicodeScalarView(scalars[position..<min(position + 4, scalars.count)]))
                    let value = try #require(UInt32(hex, radix: 16), "bad escape \(hex.debugDescription)")
                    name.append(try #require(Unicode.Scalar(value)))
                    position += 4
                default:
                    Issue.record("unknown escape \\\(escape)")
                }
            default:
                name.append(scalar)
            }
        }
        Issue.record("unterminated quote: \(String(String.UnicodeScalarView(scalars)).debugDescription)")
        return String(name)
    }
}

// MARK: - Helpers

/// Runs `body` with FlattenCore's text in one language, whatever the Mac is set to.
func inLanguage<T>(_ language: String, _ body: () throws -> T) throws -> T {
    let folder = try #require(Bundle.module.path(forResource: language, ofType: "lproj"))
    let bundle = try #require(Bundle(path: folder))
    return try Localization.$bundle.withValue(bundle) { try body() }
}

func inEnglish<T>(_ body: () throws -> T) throws -> T { try inLanguage("en", body) }
func inChinese<T>(_ body: () throws -> T) throws -> T { try inLanguage("zh-Hans", body) }

/// Compares exact characters. Swift's `==` treats "é" and "e" + combining accent as equal, which
/// would hide exactly the mix-ups these tests look for.
private func same(_ a: String?, _ b: String?) -> Bool {
    guard let a, let b else { return a == nil && b == nil }
    return a.utf8.elementsEqual(b.utf8)
}

/// Creates a file holding its own relative path, and any folders above it, with POSIX calls,
/// which keep every character of a name as given (Foundation's file APIs decompose "é").
/// False if the volume refuses a name.
private func makeFile(_ root: String, _ relativePath: String) -> Bool {
    guard makeFolders(root, PathUtilities.parent(relativePath)) else { return false }
    let fd = open(root + "/" + relativePath, O_WRONLY | O_CREAT | O_EXCL, 0o644)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    let bytes = Array(relativePath.utf8)
    return write(fd, bytes, bytes.count) == bytes.count
}

private func makeFolders(_ root: String, _ relativePath: String) -> Bool {
    var path = root
    for name in relativePath.unicodeScalars.split(separator: "/") {
        path += "/" + String(name)
        if mkdir(path, 0o755) != 0 && errno != EEXIST { return false }
    }
    return true
}

/// `relativePath` as the volume spells it: HFS+ stores names decomposed, other disks as given.
private func onDiskPath(_ root: String, _ relativePath: String) -> String? {
    var target = stat()
    guard !relativePath.isEmpty, lstat(root + "/" + relativePath, &target) == 0 else { return nil }
    let parent = PathUtilities.parent(relativePath)
    let parentOnDisk = parent.isEmpty ? "" : (onDiskPath(root, parent) ?? parent) + "/"
    guard case .success(let names) = FileSystemPrimitives.listDirectory(root + "/" + parentOnDisk) else { return nil }
    for name in names {
        var other = stat()
        if lstat(root + "/" + parentOnDisk + name, &other) == 0, other.st_ino == target.st_ino, other.st_dev == target.st_dev {
            return parentOnDisk + name
        }
    }
    return nil
}

private func readFile(_ path: String) -> String? {
    let fd = open(path, O_RDONLY)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var bytes: [UInt8] = []
    var buffer = [UInt8](repeating: 0, count: 4096)
    while case let count = read(fd, &buffer, buffer.count), count > 0 {
        bytes += buffer[..<count]
    }
    return String(decoding: bytes, as: UTF8.self)
}
