import Foundation

extension FlattenReport {
    /// The whole report as text for people to read, in the app's language: for saving or copying.
    ///
    /// Each moved item, trashed folder and problem is a line of its own, indented two spaces.
    /// Names are as they are unless they could be misread; then they are quoted and escaped
    /// (see `ReportQuoting`). The fields of a line are separated by two spaces or more, which a
    /// name shown as it is never contains, so a script can split them apart exactly.
    public func plainText() -> String {
        let header = [
            localized("Flatten Folder report"),
            folderLine,
            localized("Date: \(startedAt.formatted(date: .long, time: .standard))"),
        ] + wholeFolderLines
        return Self.assemble(header: header, body: sections)
    }

    /// Several folders flattened together, as one text: the header, then for each folder a
    /// "Folder:" line, with any lines about the folder as a whole, and after it that folder's
    /// sections, as in a one-folder report. A single report is the same as `plainText()`.
    public static func plainText(for reports: [FlattenReport]) -> String {
        if reports.count == 1 { return reports[0].plainText() }
        let date = reports.map(\.startedAt).min() ?? Date()
        let header = [
            localized("Flatten Folder report"),
            localized("Date: \(date.formatted(date: .long, time: .standard))"),
        ]
        var body: [String] = []
        for report in reports {
            body.append("")
            body.append(report.folderLine)
            body += report.wholeFolderLines
            body += report.sections
        }
        return assemble(header: header, body: body)
    }

    private var folderLine: String {
        localized("Folder: \(ReportQuoting.field(rootPath))")
    }

    /// Problems with the folder as a whole, such as being stopped early.
    private var wholeFolderLines: [String] {
        problems.filter { $0.path.isEmpty }.map { ReportQuoting.oneLine($0.message) }
    }

    /// The moved items, the trashed folders and any problems, each section after a blank line.
    private var sections: [String] {
        var body: [String] = [""]
        if moved.isEmpty {
            body.append(localized("Nothing was moved into \(ReportQuoting.inline(rootName))."))
        } else {
            let items = localized("\(moved.count) items")
            body.append(localized("Moved \(items) into \(ReportQuoting.inline(rootName)) (\(renamedCount) renamed):"))
            for item in moved {
                var line = "  " + ReportQuoting.field(item.originalPath) + "  →  " + ReportQuoting.field(item.newName)
                if item.wasRenamed {
                    line += "    " + localized("[renamed: \(ReportQuoting.inline(item.originalName)) was taken]")
                }
                if let metadataFile = item.appleDoubleName {
                    line += "    " + localized("(with its metadata file \(ReportQuoting.inline(metadataFile)))")
                }
                body.append(line)
            }
        }

        body.append("")
        if removedFolders.isEmpty {
            body.append(localized("No folders were moved to the Trash."))
        } else {
            let folders = localized("\(removedFolders.count) empty folders")
            body.append(localized("Moved \(folders) to the Trash:"))
            for folder in removedFolders {
                body.append("  " + ReportQuoting.field(folder.path))
            }
        }

        let listed = problems.filter { !$0.path.isEmpty }
        if !listed.isEmpty {
            body.append("")
            body.append(localized("Problems (\(listed.count)):"))
            for problem in listed {
                body.append("  " + ReportQuoting.field(problem.path) + "  —  " + ReportQuoting.oneLine(problem.message))
            }
        }
        return body
    }

    private static func assemble(header: [String], body: [String]) -> String {
        var header = header
        // A straight double quote only ever opens or closes a quoted name, so explain them when
        // there are any.
        if (header + body).contains(where: { $0.unicodeScalars.contains("\"") }) {
            header.append(localized(#"Names in "straight quotes" have unusual characters, written as escapes: \" for ", \\ for \, \n for a line break, \r for a carriage return, \t for a tab, \uXXXX for character U+XXXX."#))
        }
        return (header + body).joined(separator: "\n") + "\n"
    }
}
