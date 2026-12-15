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
    /// Which flattened folder it belongs to: an index into the reports.
    let folder: Int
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
    /// One per folder, in the order they were flattened.
    let reports: [FlattenReport]
    let rows: [ResultRow]
    /// How to name each folder in the folder menu and the Folder column: its name, or its full
    /// path where two folders have the same name.
    let folderTitles: [String]
    @Published private(set) var counts: [ResultFilter: Int] = [:]
    @Published var filter: ResultFilter = .all { didSet { refresh() } }
    /// The one folder shown, or nil for all of them.
    @Published var folder: Int? { didSet { recount(); refresh() } }
    /// What the filter field holds. The list follows once typing pauses.
    @Published var search = "" { didSet { refreshSoon() } }
    @Published private(set) var visibleRows: [ResultRow] = []
    /// Changes whenever the rows shown change. The table is then built afresh, which with thousands
    /// of rows is far quicker than comparing old and new; it starts again at the top.
    @Published private(set) var generation = 0
    private var pendingRefresh: Task<Void, Never>?
    /// Each row's text as the filter field matches it, folded once rather than on every search.
    private lazy var searchTexts: [String] = rows.map { Self.fold($0.original + "\n" + $0.result + "\n" + $0.note) }

    init(reports: [FlattenReport]) {
        self.reports = reports
        rows = reports.indices.reduce(into: []) { rows, index in Self.addRows(for: reports[index], folder: index, to: &rows) }
        let names = reports.map(\.rootName)
        folderTitles = reports.map { report in
            names.filter { $0 == report.rootName }.count > 1 ? report.rootPath : report.rootName
        }
        recount()
        refresh()
    }

    var isSeveral: Bool { reports.count > 1 }

    var headline: String {
        let stopped = reports.contains(where: \.stoppedEarly)
        guard isSeveral else {
            let name = ReportQuoting.inline(reports[0].rootName)
            return stopped ? String(localized: "Stopped flattening \(name)") : String(localized: "Flattened \(name)")
        }
        return stopped
            ? String(localized: "Stopped part-way through \(reports.count) folders")
            : String(localized: "Flattened \(reports.count) folders")
    }

    /// For all the folders together.
    var summary: String {
        let moved = reports.reduce(0) { $0 + $1.moved.count }
        let renamed = reports.reduce(0) { $0 + $1.renamedCount }
        let removed = reports.reduce(0) { $0 + $1.removedFolders.count }
        let problems = reports.reduce(0) { $0 + $1.problems.count }
        let items = String(localized: "\(moved) items")
        let folders = String(localized: "\(removed) empty folders")
        var parts = [String(localized: "Moved \(items) (\(renamed) renamed)"),
                     String(localized: "\(folders) moved to the Trash")]
        if problems > 0 { parts.append(String(localized: "\(problems) problems")) }
        return parts.joined(separator: " · ")
    }

    var hasProblems: Bool { reports.contains { !$0.problems.isEmpty } }

    /// The full path of the folder shown, when it's one folder.
    var shownFolderPath: String? {
        isSeveral ? folder.map { reports[$0].rootPath } : reports[0].rootPath
    }

    var companionNote: String? {
        let count = reports.reduce(0) { total, report in
            report.moved.reduce(total) { $1.appleDoubleName == nil ? $0 : $0 + 1 }
        }
        guard count > 0 else { return nil }
        return String(localized: "\(count) items also brought along their hidden “._” metadata file (used on exFAT/FAT disks), renamed to match.")
    }

    /// The counts on the category buttons, for the folder shown.
    private func recount() {
        let shown = rows.filter { folder == nil || $0.folder == folder }
        counts = Dictionary(uniqueKeysWithValues: ResultFilter.allCases.map { filter in
            (filter, shown.reduce(0) { filter.includes($1.category) ? $0 + 1 : $0 })
        })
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
            (folder == nil || row.folder == folder) && filter.includes(row.category)
                && (query.isEmpty || texts[row.id].range(of: query, options: .literal) != nil)
        }
        generation += 1
    }

    /// Ignores case, as the user's language does, and how an accented letter happens to be encoded.
    private static func fold(_ text: String) -> String {
        text.folding(options: .caseInsensitive, locale: .current).precomposedStringWithCanonicalMapping
    }

    private static func addRows(for report: FlattenReport, folder: Int, to rows: inout [ResultRow]) {
        let root = report.rootPath
        rows.reserveCapacity(rows.count + report.moved.count + report.removedFolders.count + report.problems.count)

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
                id: rows.count, category: item.wasRenamed ? .renamed : .moved, folder: folder,
                original: item.originalPath, result: item.newName,
                note: notes.joined(separator: " · "), revealPath: root + "/" + item.newName))
        }
        // Where each outermost folder went in the Trash; the folders inside it went along.
        var trashLocations: [String: String] = [:]
        for removed in report.removedFolders {
            if let url = removed.trashURL { trashLocations[removed.trashedWith] = url.path(percentEncoded: false) }
        }
        for removed in report.removedFolders {
            let outermost = removed.path == removed.trashedWith
            // Scalars, as elsewhere: a name may begin with a combining mark that joins the "/".
            let insideOutermost = String(removed.path.unicodeScalars.dropFirst(removed.trashedWith.unicodeScalars.count))
            rows.append(ResultRow(
                id: rows.count, category: .removedFolder, folder: folder,
                original: removed.path + "/", result: String(localized: "Trash"),
                note: outermost
                    ? String(localized: "Empty folder moved to the Trash")
                    : String(localized: "Empty; in the Trash inside \(ReportQuoting.inline(removed.trashedWith))"),
                revealPath: trashLocations[removed.trashedWith].map { $0 + insideOutermost }))
        }
        for problem in report.problems {
            rows.append(ResultRow(
                id: rows.count, category: .problem, folder: folder,
                original: problem.path.isEmpty ? String(localized: "(whole folder)") : problem.path, result: "—",
                note: problem.message, revealPath: problem.path.isEmpty ? root : root + "/" + problem.path))
        }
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

    /// The folder shown, or all of them.
    func revealFolder() {
        let paths = shownFolderPath.map { [$0] } ?? reports.map(\.rootPath)
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
    }

    func copy(_ ids: Set<ResultRow.ID>) {
        let text = ids.sorted().map { id in
            let row = rows[id]
            return [row.original, row.result, row.note].filter { !$0.isEmpty }.joined(separator: "\t")
        }.joined(separator: "\n")
        writeToPasteboard(text)
    }

    /// The whole report as text, the same as Save Report writes: every folder, whichever is shown.
    func copyReport() {
        writeToPasteboard(FlattenReport.plainText(for: reports))
    }

    func saveReport() {
        let panel = NSSavePanel()
        let what = isSeveral ? String(localized: "\(reports.count) folders") : reports[0].rootName
        panel.nameFieldStringValue = String(localized: "Flatten Folder report - \(what).txt")
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try FlattenReport.plainText(for: reports).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModalAcceptingRequests()
        }
    }

    private func writeToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// The report window: every moved item, renamed item, removed folder and problem, filterable, for
/// one folder or several flattened together.
@MainActor
final class ResultsWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    init(reports: [FlattenReport]) {
        let model = ResultsModel(reports: reports)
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

/// The category buttons, each as wide as its own label. SwiftUI's segmented picker makes them all
/// as wide as the longest one, which with large counts left no room for the Filter field.
private struct CategoryButtons: NSViewRepresentable {
    @Binding var selection: ResultFilter
    /// In the order of `ResultFilter.allCases`.
    let titles: [String]

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: titles, trackingMode: .selectOne, target: context.coordinator,
                                         action: #selector(Coordinator.choose(_:)))
        control.segmentDistribution = .fillProportionally
        control.cell?.setAccessibilityLabel(String(localized: "Show"))  // VoiceOver reads the cell, not the control
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        for (segment, title) in titles.enumerated() where control.label(forSegment: segment) != title {
            control.setLabel(title, forSegment: segment)
        }
        control.selectedSegment = ResultFilter.allCases.firstIndex(of: selection) ?? 0
    }

    /// No wider than the labels need; narrower in a narrow window.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView control: NSSegmentedControl, context: Context) -> CGSize? {
        let full = control.intrinsicContentSize
        return CGSize(width: min(proposal.width ?? full.width, full.width), height: full.height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<ResultFilter>

        init(selection: Binding<ResultFilter>) { self.selection = selection }

        @objc func choose(_ control: NSSegmentedControl) {
            selection.wrappedValue = ResultFilter.allCases[control.selectedSegment]
        }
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
        let clean = !model.hasProblems
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: clean ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 28))
                .foregroundStyle(clean ? Color.green : Color.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.headline)
                    .font(.title3.weight(.semibold))
                Text(model.summary)
                if let path = model.shownFolderPath {
                    Text(path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if let note = model.companionNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .layoutPriority(1)
            if model.isSeveral {
                // Up here: the row of category buttons and the Filter field has no room for it.
                Spacer(minLength: 12)
                folderPicker
            }
        }
    }

    /// Which folder's rows to show, when several were flattened.
    private var folderPicker: some View {
        Picker("Folder", selection: $model.folder) {
            Text("All Folders").tag(Int?.none)
            Divider()
            ForEach(model.reports.indices, id: \.self) { index in
                Text(model.folderTitles[index]).tag(Int?.some(index))
            }
        }
        .labelsHidden()
        .frame(maxWidth: 280, alignment: .trailing)  // in line with the Filter field below
    }

    private var controls: some View {
        HStack(spacing: 12) {
            CategoryButtons(selection: $model.filter, titles: ResultFilter.allCases.map { filter in
                String(localized: "\(filter.title) (\(model.counts[filter, default: 0]))")
            })
            .layoutPriority(1)  // at their full width, but never at the cost of the field's minimum
            Spacer(minLength: 8)
            TextField("Filter", text: $model.search)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 120, maxWidth: 220)
        }
    }

    private var table: some View {
        // The ideal widths together fit the window as it opens, with the Folder column and without.
        Table(model.visibleRows, selection: $selection) {
            // Declared either way and hidden for one folder: a column inside `if` needs macOS 14.4.
            TableColumn("Folder") { row in
                Text(model.folderTitles[row.folder])
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.reports[row.folder].rootPath)
            }
            .width(min: 80, ideal: 100)
            .defaultVisibility(model.isSeveral ? .visible : .hidden)
            TableColumn("Original Location") { row in
                Text(row.original)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(row.original)
            }
            .width(min: 180, ideal: 280)
            TableColumn("Now") { row in
                Text(row.result)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .fontWeight(row.category == .renamed ? .semibold : .regular)
                    .foregroundStyle(row.category == .renamed ? Color.orange : Color.primary)
                    .help(row.result)
            }
            .width(min: 120, ideal: 190)
            TableColumn("Note") { row in
                Text(row.note)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(row.category == .problem ? Color.red : Color.secondary)
                    .help(row.note)
            }
            .width(min: 100, ideal: 240)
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
            Button(model.shownFolderPath == nil ? "Show Folders" : "Show Folder", action: model.revealFolder)
            Button("Done", action: close)
        }
    }
}
