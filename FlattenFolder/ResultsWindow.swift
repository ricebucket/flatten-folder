import AppKit
import FlattenCore
import SwiftUI
import UniformTypeIdentifiers

/// One line of the results table.
struct ResultRow: Identifiable, Hashable {
    enum Category: Hashable {
        case moved, renamed, removedFolder, problem
    }

    let id: Int
    let category: Category
    /// Where the item was, relative to the flattened folder.
    let original: String
    /// Its name now, or where it went.
    let result: String
    let note: String
    /// What "Reveal in Finder" should show.
    let revealPath: String?
}

enum ResultFilter: CaseIterable, Identifiable {
    case all, moved, renamed, removedFolders, problems

    var id: Self { self }

    var title: String {
        switch self {
        case .all: return String(localized: "All")
        case .moved: return String(localized: "Moved")
        case .renamed: return String(localized: "Renamed")
        case .removedFolders: return String(localized: "Removed Folders")
        case .problems: return String(localized: "Problems")
        }
    }

    func includes(_ category: ResultRow.Category) -> Bool {
        switch self {
        case .all: return true
        case .moved: return category == .moved || category == .renamed
        case .renamed: return category == .renamed
        case .removedFolders: return category == .removedFolder
        case .problems: return category == .problem
        }
    }
}

@MainActor
final class ResultsModel: ObservableObject {
    let report: FlattenReport
    let rows: [ResultRow]
    let counts: [ResultFilter: Int]
    @Published var filter: ResultFilter = .all { didSet { refresh() } }
    /// What the filter field holds. The list follows once typing pauses.
    @Published var search = "" { didSet { refreshSoon() } }
    @Published private(set) var visibleRows: [ResultRow] = []
    /// Changes whenever the rows shown change. The table is then built afresh, which with thousands
    /// of rows is far quicker than comparing old and new; it starts again at the top.
    @Published private(set) var generation = 0
    private var pendingRefresh: Task<Void, Never>?
    /// Each row's text as the filter field matches it, folded once rather than on every search.
    private lazy var searchTexts: [String] = rows.map { Self.fold($0.original + "\n" + $0.result + "\n" + $0.note) }

    init(report: FlattenReport) {
        self.report = report
        let rows = Self.makeRows(report)
        self.rows = rows
        counts = Dictionary(uniqueKeysWithValues: ResultFilter.allCases.map { filter in
            (filter, rows.reduce(0) { filter.includes($1.category) ? $0 + 1 : $0 })
        })
        refresh()
    }

    var headline: String {
        let name = ReportQuoting.inline(report.rootName)
        return report.stoppedEarly ? String(localized: "Stopped flattening \(name)") : String(localized: "Flattened \(name)")
    }

    var summary: String {
        let items = String(localized: "\(report.moved.count) items")
        let folders = String(localized: "\(report.removedFolders.count) empty folders")
        var parts = [String(localized: "Moved \(items) (\(report.renamedCount) renamed)"),
                     String(localized: "\(folders) moved to the Trash")]
        if !report.problems.isEmpty { parts.append(String(localized: "\(report.problems.count) problems")) }
        return parts.joined(separator: " · ")
    }

    var companionNote: String? {
        let count = report.moved.reduce(0) { $1.appleDoubleName == nil ? $0 : $0 + 1 }
        guard count > 0 else { return nil }
        return String(localized: "\(count) items also brought along their hidden “._” metadata file (used on exFAT/FAT disks), renamed to match.")
    }

    private func refreshSoon() {
        pendingRefresh?.cancel()
        pendingRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private func refresh() {
        pendingRefresh?.cancel()
        pendingRefresh = nil
        let query = Self.fold(search.trimmingCharacters(in: .whitespacesAndNewlines))
        let texts = query.isEmpty ? [] : searchTexts
        visibleRows = rows.filter { row in
            filter.includes(row.category) && (query.isEmpty || texts[row.id].range(of: query, options: .literal) != nil)
        }
        generation += 1
    }

    /// Ignores case, as the user's language does, and how an accented letter happens to be encoded.
    private static func fold(_ text: String) -> String {
        text.folding(options: .caseInsensitive, locale: .current).precomposedStringWithCanonicalMapping
    }

    private static func makeRows(_ report: FlattenReport) -> [ResultRow] {
        let root = report.rootPath
        var rows: [ResultRow] = []
        rows.reserveCapacity(report.moved.count + report.removedFolders.count + report.problems.count)

        for item in report.moved {
            var notes: [String] = []
            if item.wasRenamed {
                notes.append(String(localized: "Renamed: \(ReportQuoting.inline(item.originalName)) was already taken"))
            }
            switch item.kind {
            case .file: break
            case .package: notes.append(String(localized: "Package, moved whole"))
            case .symlink: notes.append(String(localized: "Symbolic link"))
            case .other: notes.append(String(localized: "Special file"))
            }
            rows.append(ResultRow(
                id: rows.count, category: item.wasRenamed ? .renamed : .moved,
                original: item.originalPath, result: item.newName,
                note: notes.joined(separator: " · "), revealPath: root + "/" + item.newName))
        }
        // Where each outermost folder went in the Trash; the folders inside it went along.
        var trashLocations: [String: String] = [:]
        for folder in report.removedFolders {
            if let url = folder.trashURL { trashLocations[folder.trashedWith] = url.path(percentEncoded: false) }
        }
        for folder in report.removedFolders {
            let outermost = folder.path == folder.trashedWith
            // Scalars, as elsewhere: a name may begin with a combining mark that joins the "/".
            let insideOutermost = String(folder.path.unicodeScalars.dropFirst(folder.trashedWith.unicodeScalars.count))
            rows.append(ResultRow(
                id: rows.count, category: .removedFolder,
                original: folder.path + "/", result: String(localized: "Trash"),
                note: outermost
                    ? String(localized: "Empty folder moved to the Trash")
                    : String(localized: "Empty; in the Trash inside \(ReportQuoting.inline(folder.trashedWith))"),
                revealPath: trashLocations[folder.trashedWith].map { $0 + insideOutermost }))
        }
        for problem in report.problems {
            rows.append(ResultRow(
                id: rows.count, category: .problem,
                original: problem.path.isEmpty ? String(localized: "(whole folder)") : problem.path, result: "—",
                note: problem.message, revealPath: problem.path.isEmpty ? root : root + "/" + problem.path))
        }
        return rows
    }

    // MARK: - Actions

    func reveal(_ ids: Set<ResultRow.ID>) {
        let urls = ids.sorted()
            .compactMap { rows[$0].revealPath }
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
        if urls.isEmpty {
            revealFolder()
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    func revealFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: report.rootPath)])
    }

    func copy(_ ids: Set<ResultRow.ID>) {
        let text = ids.sorted().map { id in
            let row = rows[id]
            return [row.original, row.result, row.note].filter { !$0.isEmpty }.joined(separator: "\t")
        }.joined(separator: "\n")
        writeToPasteboard(text)
    }

    /// The whole report as text, the same as Save Report writes.
    func copyReport() {
        writeToPasteboard(report.plainText())
    }

    func saveReport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = String(localized: "Flatten Folder report - \(report.rootName).txt")
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try report.plainText().write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func writeToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// The report window: every moved item, renamed item, removed folder and problem, filterable.
@MainActor
final class ResultsWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    init(report: FlattenReport) {
        let model = ResultsModel(report: report)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 580),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = model.headline
        window.minSize = NSSize(width: 660, height: 400)
        window.isReleasedWhenClosed = false
        super.init(window: window)

        let hosting = NSHostingController(rootView: ResultsView(model: model) { [weak window] in
            window?.performClose(nil)
        })
        hosting.sizingOptions = []  // the window, not the table, decides the size
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 920, height: 580))
        window.center()
        window.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

struct ResultsView: View {
    @ObservedObject var model: ResultsModel
    let close: () -> Void
    @State private var selection = Set<ResultRow.ID>()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 12)
            controls
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            table
            Divider()
            footer
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
    }

    private var header: some View {
        let clean = model.report.problems.isEmpty
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: clean ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 28))
                .foregroundStyle(clean ? Color.green : Color.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.headline)
                    .font(.title3.weight(.semibold))
                Text(model.summary)
                Text(model.report.rootPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if let note = model.companionNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Picker("Show", selection: $model.filter) {
                ForEach(ResultFilter.allCases) { filter in
                    Text("\(filter.title) (\(model.counts[filter, default: 0]))").tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: 8)
            TextField("Filter", text: $model.search)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)
        }
    }

    private var table: some View {
        Table(model.visibleRows, selection: $selection) {
            TableColumn("Original Location") { row in
                Text(row.original)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(row.original)
            }
            .width(min: 180, ideal: 340)
            TableColumn("Now") { row in
                Text(row.result)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .fontWeight(row.category == .renamed ? .semibold : .regular)
                    .foregroundStyle(row.category == .renamed ? Color.orange : Color.primary)
                    .help(row.result)
            }
            .width(min: 120, ideal: 220)
            TableColumn("Note") { row in
                Text(row.note)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(row.category == .problem ? Color.red : Color.secondary)
                    .help(row.note)
            }
        }
        .id(model.generation)
        .onChange(of: model.generation) {
            // Keep only the selected rows that are still shown.
            guard !selection.isEmpty else { return }
            selection.formIntersection(model.visibleRows.map(\.id))
        }
        .contextMenu(forSelectionType: ResultRow.ID.self) { ids in
            Button("Show in Finder") { model.reveal(ids) }
                .disabled(ids.isEmpty)
            Button("Copy") { model.copy(ids) }
                .disabled(ids.isEmpty)
        } primaryAction: { ids in
            model.reveal(ids)
        }
        .overlay {
            if model.visibleRows.isEmpty {
                (model.search.isEmpty ? Text("Nothing here.") : Text("No matches."))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("Double-click a row to show it in Finder.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Copy Report", action: model.copyReport)
            Button("Save Report…", action: model.saveReport)
            Button("Show Folder", action: model.revealFolder)
            Button("Done", action: close)
        }
    }
}
