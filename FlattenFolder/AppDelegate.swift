import AppKit
import FlattenCore

/// Receives flatten requests (from the Finder extension, `open`, or the File menu), runs them one
/// at a time, and quits once nothing is left to show.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var pendingFolders: [URL] = []
    private var currentSession: FlattenSession?
    private var resultsWindows: [ResultsWindowController] = []
    private var welcomeWindow: WelcomeWindowController?
    /// The "choose a folder" panel is open.
    private var isChoosingFolder = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ExtensionSetup.turnOnOnce { [weak self] in self?.welcomeWindow?.refreshStatus() }

        // Opened by hand rather than by the extension: explain how to use it.
        let isDefaultLaunch = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        if isDefaultLaunch && currentSession == nil && pendingFolders.isEmpty {
            showWelcome(nil)
        }
    }

    /// `flattenfolder://flatten?path=…` from the Finder extension, or a folder opened with the app.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let folder = FlattenRequest.folder(from: url) {
                enqueue(folder)
            } else if url.isFileURL {
                enqueue(url)
            }
        }
        quitIfIdle()  // e.g. a malformed request, which names no folder
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Quitting while files are moving would leave the folder half-flattened and lose the report.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let session = currentSession, session.isMovingFiles else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = String(localized: "\(ReportQuoting.inline(session.folderName)) is still being flattened.")
        alert.informativeText = String(localized: "Click Stop in its progress window first, or wait for it to finish.")
        alert.runModal()
        return .terminateCancel
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows && currentSession == nil { showWelcome(nil) }
        return true
    }

    // MARK: - Flattening

    func enqueue(_ folder: URL) {
        pendingFolders.append(folder)
        startNextSession()
    }

    private func startNextSession() {
        guard currentSession == nil, !pendingFolders.isEmpty else { return }
        let session = FlattenSession(folder: pendingFolders.removeFirst()) { [weak self] report in
            self?.sessionFinished(with: report)
        }
        currentSession = session
        session.start()
    }

    private func sessionFinished(with report: FlattenReport?) {
        currentSession = nil
        if let report { showResults(report) }
        startNextSession()
        quitIfIdle()
    }

    private func showResults(_ report: FlattenReport) {
        let controller = ResultsWindowController(report: report)
        controller.onClose = { [weak self, weak controller] in
            self?.resultsWindows.removeAll { $0 === controller }
            self?.quitIfIdle()
        }
        resultsWindows.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc func chooseFolderToFlatten(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = String(localized: "Flatten…")
        panel.message = String(localized: "Choose a folder to flatten. You’ll be asked to confirm before anything moves.")
        NSApp.activate()
        isChoosingFolder = true
        let response = panel.runModal()
        isChoosingFolder = false
        if response == .OK, let folder = panel.url {
            enqueue(folder)
        }
        quitIfIdle()
    }

    // MARK: - Welcome window

    @objc func showWelcome(_ sender: Any?) {
        if welcomeWindow == nil {
            let controller = WelcomeWindowController { [weak self] in self?.chooseFolderToFlatten(nil) }
            controller.onClose = { [weak self] in
                self?.welcomeWindow = nil
                self?.quitIfIdle()
            }
            welcomeWindow = controller
        }
        welcomeWindow?.showWindow(nil)
        welcomeWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// The app only runs while it has something to do or show.
    private func quitIfIdle() {
        DispatchQueue.main.async { [self] in
            guard currentSession == nil, pendingFolders.isEmpty, resultsWindows.isEmpty, welcomeWindow == nil,
                  !isChoosingFolder
            else { return }
            NSApp.terminate(nil)
        }
    }
}
