// Builds a folder of sample files for trying Flatten Folder by hand. Run it through
// scripts/make-test-folder.sh, which picks the Swift toolchain.
//
// Every file is dated and says where it started (photos show it in the picture), so after
// flattening you can check renames and dates in Finder with Quick Look and the Date Modified column.
import AppKit
import Darwin

let fileManager = FileManager.default
let destinationPath = CommandLine.arguments.dropFirst().first.map { ($0 as NSString).expandingTildeInPath }
    ?? (NSHomeDirectory() as NSString).appendingPathComponent("Flatten Folder Test")
let root = URL(fileURLWithPath: destinationPath, isDirectory: true).standardizedFileURL

if fileManager.fileExists(atPath: root.path) {
    FileHandle.standardError.write(Data(
        "\(root.path) already exists. Move it to the Trash first, or pass another path.\n".utf8))
    exit(1)
}

// MARK: - Helpers

let calendar = Calendar(identifier: .gregorian)

func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(
        timeZone: .current, year: year, month: month, day: day, hour: hour, minute: minute))!
}

func location(_ relativePath: String) -> URL {
    root.appendingPathComponent(relativePath)
}

func makeFolder(_ relativePath: String) throws {
    try fileManager.createDirectory(at: location(relativePath), withIntermediateDirectories: true)
}

func makeParent(of url: URL) throws {
    try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
}

/// Sets both the creation and modification dates.
func stamp(_ url: URL, _ when: Date) throws {
    try fileManager.setAttributes([.creationDate: when, .modificationDate: when], ofItemAtPath: url.path)
}

func write(_ relativePath: String, _ data: Data, _ when: Date) throws {
    let url = location(relativePath)
    try makeParent(of: url)
    // POSIX open of a plain string path keeps the name's exact UTF-8 bytes (URL would decompose
    // them), so the composed and decomposed spellings of "café.txt" stay distinct.
    let fd = open(root.path + "/" + relativePath, O_WRONLY | O_CREAT | O_EXCL, 0o644)
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
    close(fd)
    guard written == data.count else { throw POSIXError(.EIO) }
    try stamp(url, when)
}

func text(_ relativePath: String, _ contents: String, _ when: Date) throws {
    try write(relativePath, Data((contents + "\n").utf8), when)
}

func symlink(_ relativePath: String, to target: String, _ when: Date) throws {
    let url = location(relativePath)
    try makeParent(of: url)
    try fileManager.createSymbolicLink(atPath: url.path, withDestinationPath: target)
    // Date the link itself, not the item it points to.
    let seconds = Int(when.timeIntervalSince1970)
    var times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
    _ = lutimes(url.path, &times)
}

/// A TextEdit document saved as a package (.rtfd): a folder that Finder shows as one file.
func rtfdPackage(_ relativePath: String, _ contents: String, _ when: Date) throws {
    let url = location(relativePath)
    try makeParent(of: url)
    let document = NSAttributedString(string: contents, attributes: [.font: NSFont.systemFont(ofSize: 15)])
    let wrapper = try document.fileWrapper(
        from: NSRange(location: 0, length: document.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
    try wrapper.write(to: url, options: [], originalContentsURL: nil)
    for item in try fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
        try stamp(item, when)
    }
    try stamp(url, when)
}

/// A JPEG with a coloured background and a caption, so Quick Look shows where a photo came from.
func photo(width: Int, height: Int, hue: Double, title: String, caption: String) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let bounds = NSRect(x: 0, y: 0, width: width, height: height)
    let hue2 = (hue + 0.1).truncatingRemainder(dividingBy: 1)
    NSGradient(
        starting: NSColor(hue: hue, saturation: 0.5, brightness: 0.95, alpha: 1),
        ending: NSColor(hue: hue2, saturation: 0.7, brightness: 0.6, alpha: 1))!
        .draw(in: bounds, angle: -60)
    let centered = NSMutableParagraphStyle()
    centered.alignment = .center
    let h = CGFloat(height)
    (title as NSString).draw(
        in: NSRect(x: 0, y: h * 0.42, width: CGFloat(width), height: h * 0.3),
        withAttributes: [.font: NSFont.systemFont(ofSize: h * 0.2, weight: .bold),
                         .foregroundColor: NSColor.white, .paragraphStyle: centered])
    (caption as NSString).draw(
        in: NSRect(x: 0, y: h * 0.2, width: CGFloat(width), height: h * 0.18),
        withAttributes: [.font: NSFont.systemFont(ofSize: h * 0.1, weight: .medium),
                         .foregroundColor: NSColor.white.withAlphaComponent(0.85), .paragraphStyle: centered])
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.75])!
}

// MARK: - Edge Cases: small, with one of everything

let edge = "Edge Cases"
try makeFolder(edge)

// Already at the top: these never move or change.
try text("\(edge)/notes.txt", "I was already at the top of Edge Cases, so I keep my name.", date(2020, 1, 1))
try text("\(edge)/Readme.md", "# Readme\n\nAlready at the top of Edge Cases.", date(2020, 1, 1))

// Photos from three days, with the same names on each day.
for (day, names) in [(1, ["IMG_0001", "IMG_0002"]), (2, ["IMG_0001", "IMG_0002"]), (3, ["IMG_0001"])] {
    for (index, name) in names.enumerated() {
        let image = photo(width: 640, height: 480, hue: [0.08, 0.55, 0.8][day - 1],
                          title: name, caption: "Photos/2019-07-0\(day) · July \(day), 2019")
        try write("\(edge)/Photos/2019-07-0\(day)/\(name).JPG", image, date(2019, 7, day, 10, index * 5))
    }
}
try write("\(edge)/Photos/.DS_Store", Data(), date(2019, 7, 4))  // Finder metadata: stays behind

// Work: clashes, a package, links, and an archive two levels further down.
try text("\(edge)/Work/notes.txt", "I started in Edge Cases/Work.", date(2021, 3, 15, 14, 30))
try text("\(edge)/Work/README.md", "# README\n\nI started in Edge Cases/Work. My name differs from Readme.md only in case.",
         date(2021, 3, 15, 14, 30))
try rtfdPackage("\(edge)/Work/Report.rtfd", "Report\n\nI'm a package: Finder shows me as one file, so I move whole.",
                date(2021, 3, 16))
try symlink("\(edge)/Work/Shortcut to notes", to: location("\(edge)/notes.txt").path, date(2021, 3, 17))
try symlink("\(edge)/Work/Relative link (will break)", to: "../Readme.md", date(2021, 3, 17))
try text("\(edge)/Work/Archive/2018/notes.txt", "I started in Edge Cases/Work/Archive/2018.", date(2018, 12, 31, 23, 59))
try text("\(edge)/Work/Archive/2018/backup.tar.gz", "Pretend archive from 2018.", date(2018, 12, 31, 23, 59))
try text("\(edge)/Work/Archive/2019/backup.tar.gz", "Pretend archive from 2019.", date(2019, 12, 31, 23, 59))

// Hidden things: a hidden folder at the top, and a hidden file in an ordinary folder.
try text("\(edge)/.config/settings.json", "{ \"startedIn\": \"Edge Cases/.config\" }", date(2022, 5, 5, 5, 5))
try text("\(edge)/Hidden Inside/.secret", "I'm a hidden file from Edge Cases/Hidden Inside.", date(2022, 6, 6, 6, 6))

// Folders that are empty, or count as empty.
try write("\(edge)/Only DS_Store/.DS_Store", Data(), date(2022, 7, 7))
try makeFolder("\(edge)/Empty/Nested/Deeper")

// Unicode names, including two spellings of "café.txt" that the disk treats as the same name.
try text("\(edge)/Unicode/Composed/caf\u{E9}.txt", "café.txt with é as one character (composed).", date(2023, 8, 8))
try text("\(edge)/Unicode/Decomposed/cafe\u{301}.txt", "café.txt with e + accent (decomposed).", date(2023, 8, 9))
try text("\(edge)/Unicode/日本語のメモ.txt", "A Japanese file name.", date(2023, 8, 10))
try text("\(edge)/Unicode/🙂 smile.txt", "An emoji file name.", date(2023, 8, 11))

// MARK: - Many Files: 3,000 photos in 30 day folders, every name used 30 times

for day in 1...30 {
    let dayName = String(format: "Day %02d", day)
    let image = photo(width: 200, height: 150, hue: Double(day) / 30, title: dayName,
                      caption: "July \(day), 2019")
    for number in 1...100 {
        try write(String(format: "Many Files/Camera Roll/2019-07/\(dayName)/IMG_%04d.JPG", number), image,
                  date(2019, 7, day, 8 + number / 60, number % 60))
    }
}

// MARK: - Items that must not offer "Flatten Folder…"

try text("Not a folder.txt", "Right-click me: Flatten Folder… should not appear, because I'm a file.", date(2020, 2, 2))
try rtfdPackage("A package.rtfd", "Right-click me: Flatten Folder… should not appear, because Finder treats packages as files.",
                date(2020, 2, 2))
try symlink("Link to Edge Cases", to: edge, date(2020, 2, 2))

// MARK: - Instructions

try text("HOW TO TEST.txt", """
    Flatten Folder: things to try
    =============================

    Everything here is sample data, so flatten away. To start over, move this whole folder to the
    Trash and run scripts/make-test-folder.sh again.

    1. Edge Cases (small, one of everything)
       Right-click "Edge Cases", choose Flatten Folder…, and click Flatten.
       The report should say: Moved 19 items (8 renamed) · 17 empty folders moved to the Trash.

       Then look inside (press Command-Shift-Period in Finder to see hidden files):
       • Clashing names get a number, and the file nearest the top keeps its name:
           notes.txt stays; Work/notes.txt → notes-2.txt; Work/Archive/2018/notes.txt → notes-3.txt
           IMG_0001.JPG and IMG_0002.JPG from July 1 keep their names; July 2's become
           IMG_0001-2.JPG and IMG_0002-2.JPG; July 3's becomes IMG_0001-3.JPG.
           Select a photo and press Space: it shows the folder and date it came from.
           backup.tar.gz from 2018 stays; the 2019 one → backup-2.tar.gz
           Work/README.md → README-2.md, because Readme.md is already there (Mac disks ignore
           upper and lower case in names).
           The two café.txt files are spelled with different Unicode but count as the same name:
           one becomes café-2.txt.
       • Dates don't change: list view's Date Modified still shows 2018 to 2023.
       • Hidden files move too: .secret, and settings.json from the hidden .config folder.
       • Report.rtfd is a package, so it moves whole (it opens in TextEdit).
       • "Shortcut to notes" still works. "Relative link (will break)" pointed to ../Readme.md,
         which from its new place is outside the folder: links move as they are.
       • The emptied folders are in the Trash, including "Only DS_Store" (it held only Finder's
         .DS_Store file) and Empty/Nested/Deeper.

    2. Many Files (3,000 photos in 30 day folders, every name used 30 times)
       Expect: Moved 3,000 items (2,900 renamed) · 32 empty folders moved to the Trash.
       The results window lists all of them; use its filter field and the Renamed tab.
       To try Stop, click it while files are moving: what's left stays put and no folder is removed.

    3. These should NOT show Flatten Folder… when you right-click them:
       • Not a folder.txt (a file)
       • A package.rtfd (Finder treats packages as files)
       • Link to Edge Cases (a link, not a folder)
       • Edge Cases and Many Files selected together (one folder at a time)

    4. Also try:
       • Click Cancel in the confirmation: nothing changes.
       • Flatten Edge Cases a second time: it has no subfolders left, so there's nothing to do.
       • Press Command-Q while Many Files is being flattened: the app won't quit half-way.
    """, date(2020, 1, 1))

print("Created \(root.path)")
