import AppKit
import FlattenCore

/// One flatten, start to finish: check the folder, scan it, ask for confirmation, flatten it, and
/// hand the report back. Nothing on disk changes until the user clicks Flatten.
@MainActor
final class FlattenSession {
    private let folder: URL
    private let completion: (FlattenReport?) -> Void
    private var progressWindow: ProgressWindowController?
    /// True from the click on Flatten until the report is ready: quitting then would stop half-way.
    private(set) var isMovingFiles = false

    init(folder: URL, completion: @escaping (FlattenReport?) -> Void) {
        self.folder = folder
        self.completion = completion
    }

    var folderName: String {
        FileManager.default.displayName(atPath: folder.path(percentEncoded: false))
    }

    /// The folder's name inside a sentence, quoted the way the report quotes names.
    private var quotedName: String { ReportQuoting.inline(folderName) }

    func start() {
        NSApp.activate()
        if case .ineligible(let reason) = FolderEligibility.check(folder) {
            showAlert(String(localized: "\(quotedName) can’t be flattened"), reason)
            completion(nil)
            return
        }
        scan()
    }

    // MARK: - Scan

    private func scan() {
        let stop = StopFlag()
        let progress = ProgressWindowController(
            title: String(localized: "Scanning \(quotedName)…"), buttonTitle: String(localized: "Cancel")
        ) {
            stop.stop()
        }
        progress.show(after: 0.4)  // only appears if scanning takes a moment
        progressWindow = progress

        let folder = self.folder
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
            DispatchQueue.main.async { self.scanFinished(result) }
        }
    }

    private func scanFinished(_ result: Result<FlattenPlan, Error>) {
        progressWindow?.close()
        progressWindow = nil

        let plan: FlattenPlan
        switch result {
        case .success(let found):
            plan = found
        case .failure(let error):
            if !(error is CancellationError) {
                showAlert(String(localized: "Couldn’t look inside \(quotedName)"), error.localizedDescription)
            }
            completion(nil)
            return
        }

        if plan.hasNothingToDo {
            showAlert(String(localized: "\(quotedName) has no subfolders"),
                      String(localized: "There’s nothing to flatten."), style: .informational)
            completion(nil)
            return
        }
        guard confirm() else {
            completion(nil)
            return
        }
        run(plan)
    }

    private func confirm() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Flatten \(quotedName)?")
        let flatten = alert.addButton(withTitle: String(localized: "Flatten"))
        flatten.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))  // also Escape
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: - Flatten

    private func run(_ plan: FlattenPlan) {
        isMovingFiles = true
        let stop = StopFlag()
        let progress = ProgressWindowController(
            title: String(localized: "Flattening \(quotedName)…"), buttonTitle: String(localized: "Stop")
        ) {
            stop.stop()
        }
        progress.show()
        progressWindow = progress

        let throttle = Throttle()
        DispatchQueue.global(qos: .userInitiated).async {
            let report = FlattenExecutor().run(plan, progress: { update in
                guard throttle.isReady() else { return }
                DispatchQueue.main.async {
                    switch update.stage {
                    case .moving:
                        progress.update(
                            detail: String(localized: "Moving \(update.completed + 1) of \(update.total): \(update.currentItem)"),
                            fraction: Double(update.completed) / Double(max(update.total, 1)))
                    case .removingFolders:
                        progress.update(
                            detail: String(localized: "Moving empty folders to the Trash: \(update.currentItem)"), fraction: nil)
                        progress.disableButton()  // the remaining step only removes verified-empty folders
                    }
                }
            }, isCancelled: { stop.isStopped })

            DispatchQueue.main.async {
                self.progressWindow?.close()
                self.progressWindow = nil
                self.isMovingFiles = false
                self.completion(report)
            }
        }
    }

    private func showAlert(_ title: String, _ message: String, style: NSAlert.Style = .warning) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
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
