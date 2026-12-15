import AppKit
import FlattenCore

/// One request, start to finish: check the folders, scan them, ask once for confirmation, flatten
/// them one after another, and hand the reports back. Nothing on disk changes until the user
/// clicks Flatten.
///
/// A single folder that can't be flattened gets a message saying why. With several folders, the
/// confirmation lists the ones that can't be flattened below the others; a folder with nothing to
/// flatten, or inside another chosen folder (flattening that one empties it anyway), is left out.
@MainActor
final class FlattenSession {
    private let folders: [URL]
    private let completion: ([FlattenReport]) -> Void
    private var progressWindow: ProgressWindowController?
    /// What the scans found, in the order the folders were chosen.
    private var plans: [FlattenPlan] = []
    /// Chosen folders that can't be flattened, by path.
    private var refused: [String] = []
    /// True from the click on Flatten until the last report is ready: quitting then would stop half-way.
    private(set) var isMovingFiles = false
    /// The folder being scanned or flattened.
    private(set) var folderName = ""

    init(folders: [URL], completion: @escaping ([FlattenReport]) -> Void) {
        var seen = Set<String>()
        self.folders = folders.filter { seen.insert(Self.path(of: $0)).inserted }  // the same folder twice is one
        self.completion = completion
    }

    private var isSeveral: Bool { folders.count > 1 }

    /// This request is for exactly these folders, and hasn't been answered yet.
    func isAsking(about folders: [URL]) -> Bool {
        !isMovingFiles && Self.sameFolders(self.folders, folders)
    }

    static func sameFolders(_ one: [URL], _ other: [URL]) -> Bool {
        Set(one.map(path(of:))) == Set(other.map(path(of:)))
    }

    func start() {
        NSApp.activate()
        var toScan: [URL] = []
        for folder in folders {
            if case .ineligible(let reason) = FolderEligibility.check(folder) {
                guard isSeveral else {
                    showAlert(String(localized: "\(Self.quotedName(folder)) can’t be flattened."), reason)
                    return finish([])
                }
                refused.append(Self.path(of: folder))
            } else {
                toScan.append(folder)
            }
        }
        scan(toScan)
    }

    // MARK: - Scan

    private func scan(_ toScan: [URL]) {
        guard !toScan.isEmpty else { return scansFinished() }
        let stop = StopFlag()
        let progress = ProgressWindowController(title: "", buttonTitle: String(localized: "Cancel")) {
            stop.stop()
        }
        progress.show(after: 0.4)  // only appears if scanning takes a moment
        progressWindow = progress
        scanNext(toScan, index: 0, stop: stop, progress: progress)
    }

    private func scanNext(_ toScan: [URL], index: Int, stop: StopFlag, progress: ProgressWindowController) {
        guard index < toScan.count else {
            closeProgress()
            return scansFinished()
        }
        let folder = toScan[index]
        folderName = Self.displayName(folder)
        let quotedName = ReportQuoting.inline(folderName)
        progress.update(title: toScan.count > 1
            ? String(localized: "Scanning \(quotedName) (\(index + 1) of \(toScan.count))…")
            : String(localized: "Scanning \(quotedName)…"))
        progress.update(detail: "", fraction: nil)

        let throttle = Throttle()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try FlattenPlanner().makePlan(for: folder, progress: { update in
                    guard throttle.isReady() else { return }
                    let items = String(localized: "\(update.itemsFound) items")
                    let folders = String(localized: "\(update.foldersScanned) folders")
                    let detail = String(localized: "Found \(items) in \(folders)")
                    DispatchQueue.main.async { progress.update(detail: detail, fraction: nil) }
                }, isCancelled: { stop.isStopped })
            }
            DispatchQueue.main.async {
                // Cancel counts even if it came after the scan's last look at it.
                guard !stop.isStopped, self.takeIn(result, for: folder) else {
                    self.closeProgress()
                    return self.finish([])
                }
                self.scanNext(toScan, index: index + 1, stop: stop, progress: progress)
            }
        }
    }

    /// Adds one folder's scan to the plans, or the folder to those that can't be flattened. False
    /// if that's the end of the request: the scan was cancelled, or the only folder can't be
    /// flattened (and the user has been told why).
    private func takeIn(_ result: Result<FlattenPlan, Error>, for folder: URL) -> Bool {
        let quotedName = Self.quotedName(folder)
        let plan: FlattenPlan
        switch result {
        case .success(let found):
            plan = found
        case .failure(let error):
            if error is CancellationError { return false }
            guard isSeveral else {
                showAlert(String(localized: "Flatten Folder couldn’t look inside \(quotedName)."), error.localizedDescription)
                return false
            }
            refused.append(Self.path(of: folder))
            return true
        }

        if plan.hasNothingToDo {
            guard isSeveral else {
                if plan.problems.isEmpty {
                    showAlert(String(localized: "\(quotedName) has no subfolders."),
                              String(localized: "There’s nothing to flatten."), style: .informational)
                } else {
                    // It has subfolders, but every one was skipped (another disk, unreadable, …).
                    showAlert(String(localized: "Nothing in \(quotedName) can be flattened."), Self.describe(plan.problems))
                }
                return false
            }
            // Among several, a folder with no subfolders is simply left out.
            if !plan.problems.isEmpty { refused.append(Self.path(of: folder)) }
            return true
        }
        // The scan works on the folder the path really leads to: judge that one too.
        let resolved = URL(fileURLWithPath: plan.rootPath, isDirectory: true)
        if case .ineligible(let reason) = FolderEligibility.check(resolved) {
            guard isSeveral else {
                showAlert(String(localized: "\(quotedName) can’t be flattened."), reason)
                return false
            }
            refused.append(Self.path(of: folder))
            return true
        }
        plans.append(plan)
        return true
    }

    private func scansFinished() {
        let toFlatten = FlattenPlan.withoutOverlaps(plans)
        guard !toFlatten.isEmpty else {
            // Only with several folders: a single one has had its own message already.
            if refused.isEmpty {
                showAlert(String(localized: "None of these folders has subfolders."),
                          String(localized: "There’s nothing to flatten."), style: .informational)
            } else {
                showAlert(String(localized: "None of these folders can be flattened."), "",
                          list: Self.pathList(refused.map(ReportQuoting.field)))
            }
            return finish([])
        }
        guard confirm(toFlatten) else { return finish([]) }
        run(toFlatten)
    }

    private func confirm(_ toFlatten: [FlattenPlan]) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = toFlatten.count == 1
            ? String(localized: "Flatten \(ReportQuoting.inline(Self.displayName(toFlatten[0])))?")
            : String(localized: "Flatten \(toFlatten.count) folders?")
        // Where each one is, in full: a folder's name alone can be the same as another's.
        let paths = toFlatten.map { ReportQuoting.field($0.rootPath) }
        if toFlatten.count == 1 && refused.isEmpty {
            alert.informativeText = paths[0]
        } else {
            alert.accessoryView = Self.pathList(paths, then: refused.isEmpty
                ? nil : (String(localized: "Can’t be flattened:"), refused.map(ReportQuoting.field)))
        }
        let flatten = alert.addButton(withTitle: String(localized: "Flatten"))
        flatten.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))  // also Escape
        NSApp.activate()
        return alert.runModalAcceptingRequests() == .alertFirstButtonReturn
    }

    // MARK: - Flatten

    private func run(_ toFlatten: [FlattenPlan]) {
        isMovingFiles = true
        let stop = StopFlag()
        let progress = ProgressWindowController(title: "", buttonTitle: String(localized: "Stop")) {
            stop.stop()
        }
        progress.show()
        progressWindow = progress
        runNext(toFlatten, index: 0, reports: [], stop: stop, progress: progress)
    }

    private func runNext(_ toFlatten: [FlattenPlan], index: Int, reports: [FlattenReport],
                         stop: StopFlag, progress: ProgressWindowController) {
        guard index < toFlatten.count, !stop.isStopped else {
            // Stop ends the whole request: the folders whose turn hasn't come are left as they are.
            let notStarted = toFlatten[index...].map { FlattenReport.notStarted(rootPath: $0.rootPath) }
            closeProgress()
            isMovingFiles = false
            return finish(reports + notStarted)
        }
        let plan = toFlatten[index]
        folderName = Self.displayName(plan)
        let quotedName = ReportQuoting.inline(folderName)
        progress.update(title: toFlatten.count > 1
            ? String(localized: "Flattening \(quotedName) (\(index + 1) of \(toFlatten.count))…")
            : String(localized: "Flattening \(quotedName)…"))
        progress.update(detail: "", fraction: nil)
        progress.enableButton()

        let throttle = Throttle()
        DispatchQueue.global(qos: .userInitiated).async {
            var stage = RunProgress.Stage.moving
            let report = FlattenExecutor().run(plan, progress: { update in
                // A change of stage always gets through, so Stop is never left on by mistake.
                let isNewStage = update.stage != stage
                stage = update.stage
                guard isNewStage || throttle.isReady() else { return }
                DispatchQueue.main.async {
                    switch update.stage {
                    case .moving:
                        progress.update(
                            detail: String(localized: "Moving \(update.completed + 1) of \(update.total): \(update.currentItem)"),
                            fraction: Double(update.completed) / Double(max(update.total, 1)))
                    case .removingFolders:
                        progress.update(
                            detail: update.currentItem.isEmpty
                                ? String(localized: "Moving empty folders to the Trash…")
                                : String(localized: "Moving empty folders to the Trash: \(update.currentItem)"),
                            fraction: nil)
                        progress.disableButton()  // the remaining step only removes verified-empty folders
                    }
                }
            }, isCancelled: { stop.isStopped })

            DispatchQueue.main.async {
                self.runNext(toFlatten, index: index + 1, reports: reports + [report], stop: stop, progress: progress)
            }
        }
    }

    // MARK: - Helpers

    private func finish(_ reports: [FlattenReport]) {
        completion(reports)
    }

    private func closeProgress() {
        progressWindow?.close()
        progressWindow = nil
    }

    /// A folder's path without a trailing slash: also what tells two chosen folders apart.
    private static func path(of folder: URL) -> String {
        var path = folder.standardizedFileURL.path(percentEncoded: false)
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }

    private static func displayName(_ folder: URL) -> String {
        FileManager.default.displayName(atPath: path(of: folder))
    }

    private static func displayName(_ plan: FlattenPlan) -> String {
        FileManager.default.displayName(atPath: plan.rootPath)
    }

    /// The folder's name inside a sentence, quoted the way the report quotes names.
    private static func quotedName(_ folder: URL) -> String {
        ReportQuoting.inline(displayName(folder))
    }

    /// The first few problems, one per line, as the report writes them: "name  —  what went wrong".
    private static func describe(_ problems: [FlattenProblem]) -> String {
        var lines = problems.prefix(5).map { problem in
            (problem.path.isEmpty ? "" : ReportQuoting.field(problem.path) + "  —  ") + problem.message
        }
        if problems.count > 5 {
            lines.append(String(localized: "and \(problems.count - 5) more"))
        }
        return lines.joined(separator: "\n")
    }

    /// Paths for an alert, one per line, optionally followed by a headed second list. Wider than
    /// the alert's own text, as tall as it needs up to a limit, then scrolling. The text can be
    /// selected and copied.
    private static func pathList(_ paths: [String], then more: (heading: String, paths: [String])? = nil) -> NSView {
        let size = NSFont.smallSystemFontSize
        let plain: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor]
        let text = NSMutableAttributedString(string: paths.joined(separator: "\n"), attributes: plain)
        if let more {
            text.append(NSAttributedString(string: "\n\n" + more.heading + "\n",
                                           attributes: [.font: NSFont.boldSystemFont(ofSize: size), .foregroundColor: NSColor.labelColor]))
            text.append(NSAttributedString(string: more.paths.joined(separator: "\n"), attributes: plain))
        }

        let width: CGFloat = 420
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 10))
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 6  // in line with the alert's title
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textStorage?.setAttributedString(text)
        var textHeight: CGFloat = 0
        if let layout = textView.layoutManager, let container = textView.textContainer {
            layout.ensureLayout(for: container)
            textHeight = ceil(layout.usedRect(for: container).height)
        }
        textView.frame.size.height = textHeight

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: min(textHeight, 240)))
        scrollView.hasVerticalScroller = textHeight > 240
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        return scrollView
    }

    private func showAlert(_ title: String, _ message: String, style: NSAlert.Style = .warning, list: NSView? = nil) {
        closeProgress()  // not left behind the message
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.accessoryView = list
        NSApp.activate()
        alert.runModalAcceptingRequests()
    }
}

/// A thread-safe "stop" switch shared with the background work.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    var isStopped: Bool { lock.withLock { stopped } }
    func stop() { lock.withLock { stopped = true } }
}

/// Limits progress updates to the UI to about 20 a second. Used from one background thread.
final class Throttle: @unchecked Sendable {
    private var last: TimeInterval = 0

    func isReady() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - last >= 0.05 else { return false }
        last = now
        return true
    }
}
