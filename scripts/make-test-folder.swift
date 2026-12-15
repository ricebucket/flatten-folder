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

// MARK: - Items that must not offer Flatten Folder

try text("Not a folder.txt", "Right-click me: Flatten Folder should not appear, because I'm a file.", date(2020, 2, 2))
try rtfdPackage("A package.rtfd", "Right-click me: Flatten Folder should not appear, because Finder treats packages as files.",
                date(2020, 2, 2))
try symlink("Link to Edge Cases", to: edge, date(2020, 2, 2))

// MARK: - Instructions

try text("HOW TO TEST.txt", """
    Flatten Folder: things to try
    =============================

    Everything here is sample data, so flatten away. To start over, move this whole folder to the
    Trash and run scripts/make-test-folder.sh again.

    1. Edge Cases (small, one of everything)
       Right-click “Edge Cases”, choose Flatten Folder, and click Flatten.
       The results window should say: Moved 19 items (8 renamed) · 17 empty folders moved to the Trash.

       Then look inside (press Command-Shift-Period in Finder to see hidden files):
       • Clashing names get a number, and the file nearest the top keeps its name:
           notes.txt stays; Work/notes.txt → notes-2.txt; Work/Archive/2018/notes.txt → notes-3.txt
           IMG_0001.JPG and IMG_0002.JPG from July 1 keep their names; July 2's become
           IMG_0001-2.JPG and IMG_0002-2.JPG; July 3's becomes IMG_0001-3.JPG.
           Select a photo and press Space: it shows the folder and date it came from.
           backup.tar.gz from 2018 keeps its name; the 2019 one → backup-2.tar.gz
           Work/README.md → README-2.md, because Readme.md is already there (Mac disks ignore
           upper and lower case in names; on a disk formatted as case-sensitive it keeps its
           name, and the results window says 7 renamed).
           The two café.txt files are spelled with different Unicode but count as the same name:
           one becomes café-2.txt.
       • Dates don't change: list view's Date Modified still shows 2018 to 2023.
       • Hidden files move too: .secret, and settings.json from the hidden .config folder.
       • Report.rtfd is a package, so it moves whole (it opens in TextEdit).
       • “Shortcut to notes” still works. “Relative link (will break)” pointed to ../Readme.md,
         which from its new place is outside the folder: links move as they are.
       • The emptied folders are in the Trash, including “Only DS_Store” (it held only Finder’s
         .DS_Store file) and Empty/Nested/Deeper.

    2. Many Files (3,000 photos in 30 day folders, every name used 30 times)
       Expect: Moved 3,000 items (2,900 renamed) · 32 empty folders moved to the Trash.
       The results window lists all of them; use its filter field and the Renamed button above
       the list.

    3. Several folders at once
       In a fresh test folder (see the top), select Edge Cases and Many Files, right-click one of
       them, and choose Flatten Folder. One confirmation lists both, and they're flattened one
       after the other. The results window shows both: Moved 3,019 items (2,908 renamed) ·
       49 empty folders moved to the Trash. The menu at its top right shows both or just one, and
       Save Report writes both into one file.
       In list view, also select a folder inside Edge Cases, such as Work: the confirmation
       doesn't list it, because flattening Edge Cases empties it anyway.

    4. These should NOT show Flatten Folder when you right-click them:
       • Not a folder.txt (a file)
       • A package.rtfd (Finder treats packages as files)
       • Link to Edge Cases (a link, not a folder)

    5. Also try:
       • Click Cancel in the confirmation: nothing changes.
       • Flatten Edge Cases a second time: it has no subfolders left, so there's nothing to do.
    """, date(2020, 1, 1))

try text("测试说明.txt", """
    展平文件夹：可以试试这些
    ========================

    这里的一切都是示例数据，可以放心展平。若要重新开始，请将整个文件夹移到废纸篓，然后再次运行
    scripts/make-test-folder.sh。

    1. Edge Cases（小型，每种情况各一个）
       右键点按“Edge Cases”，选取“展平文件夹”，然后点按“展平”。
       结果窗口应显示：已移动 19 个项目（8 个已重命名） · 17 个空文件夹已移到废纸篓。

       然后查看其中的内容（在访达中按 Command-Shift-句点可显示隐藏文件）：
       • 重名的文件会加上编号，离顶层最近的文件保留原名：
           notes.txt 不变；Work/notes.txt → notes-2.txt；Work/Archive/2018/notes.txt → notes-3.txt
           7 月 1 日的 IMG_0001.JPG 和 IMG_0002.JPG 保留原名；7 月 2 日的变为
           IMG_0001-2.JPG 和 IMG_0002-2.JPG；7 月 3 日的变为 IMG_0001-3.JPG。
           选中一张照片并按空格键：图上会显示它来自的文件夹和日期。
           2018 年的 backup.tar.gz 保留原名；2019 年的那个 → backup-2.tar.gz
           Work/README.md → README-2.md，因为 Readme.md 已经在那里（Mac 磁盘上的名称不区分大小写；
           在格式化为区分大小写的磁盘上，它会保留原名，结果窗口会显示 7 个已重命名）。
           两个 café.txt 文件的 Unicode 写法不同，但算作同一个名称：其中一个变为 café-2.txt。
       • 日期不变：列表视图中的“修改日期”仍显示 2018 年到 2023 年。
       • 隐藏文件也会移动：.secret，以及隐藏文件夹 .config 中的 settings.json。
       • Report.rtfd 是一个包，所以会整体移动（可以用“文本编辑”打开）。
       • “Shortcut to notes”仍可正常使用。“Relative link (will break)”原本指向 ../Readme.md，
         从它的新位置看，这个目标位于文件夹之外：链接会按原样移动。
       • 清空的文件夹都在废纸篓中，包括“Only DS_Store”（其中只有访达的 .DS_Store 文件）
         和 Empty/Nested/Deeper。

    2. Many Files（30 个日期文件夹中共 3,000 张照片，每个名称都用了 30 次）
       应显示：已移动 3,000 个项目（2,900 个已重命名） · 32 个空文件夹已移到废纸篓。
       结果窗口会列出全部项目；可以使用其中的过滤栏和列表上方的“已重命名”按钮。

    3. 同时展平多个文件夹
       在新建的测试文件夹中（见开头），选中 Edge Cases 和 Many Files，右键点按其中一个，然后选取
       “展平文件夹”。确认对话框会同时列出这两个文件夹，它们会依次展平。结果窗口会同时显示两者：
       已移动 3,019 个项目（2,908 个已重命名） · 49 个空文件夹已移到废纸篓。可以用其中的菜单一次只
       显示一个文件夹；“保存报告”会将两者写入同一个文件。
       在列表视图中，再选中 Edge Cases 中的一个文件夹（例如 Work）：确认对话框不会列出它，因为展平
       Edge Cases 时它也会被清空。

    4. 右键点按以下项目时，不应出现“展平文件夹”：
       • Not a folder.txt（一个文件）
       • A package.rtfd（访达将包视为文件）
       • Link to Edge Cases（一个链接，不是文件夹）

    5. 还可以试试：
       • 在确认对话框中点按“取消”：什么都不会改变。
       • 再次展平 Edge Cases：它已没有子文件夹，所以没有可展平的内容。
    """, date(2020, 1, 1))

print("Created \(root.path)")
