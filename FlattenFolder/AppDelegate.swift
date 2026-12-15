import AppKit
import FlattenCore

/// Receives flatten requests (from Finder's menu item, `open`, or the File menu), runs them one
/// at a time, and quits once nothing is left to show. A request may name several folders: they
/// are confirmed together and flattened one after another.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var pendingRequests: [[URL]] = []
    private var currentSession: FlattenSession?
    private var resultsWindows: [ResultsWindowController] = []
    private var welcomeWindow: WelcomeWindowController?
    /// The "choose a folder" panel is open.
    private var isChoosingFolder = false
    private var quitCheck: DispatchWorkItem?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
        // Finder's "Flatten Folder…" (NSServices in App-Info.plist) calls flattenFolders(_:userData:error:).
        NSApp.servicesProvider = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Opened by hand rather than for a request: explain how to use it, and make sure Finder's
        // menu offers it (right after installing, the system may not have read the app yet).
        let isDefaultLaunch = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        if isDefaultLaunch {
            NSUpdateDynamicServices()
            if currentSession == nil && pendingRequests.isEmpty { showWelcome(nil) }
        }
    }

    /// Folders opened with the app, e.g. `open -a "Flatten Folder" folder…`.
    func application(_ application: NSApplication, open urls: [URL]) {
        enqueue(urls.filter(\.isFileURL))
        quitIfIdle()
    }

    /// Finder's "Flatten Folder…", with the folders selected there.
    @objc func flattenFolders(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        enqueue(urls)
        quitIfIdle()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Quitting while files are moving would leave the folder half-flattened and lose the report.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let session = currentSession, session.isMovingFiles else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = String(localized: "\(ReportQuoting.inline(session.folderName)) is still being flattened.")
        alert.informativeText = String(localized: "Click Stop in its progress window first, or wait for it to finish.")
        alert.runModalAcceptingRequests()
        return .terminateCancel
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows && currentSession == nil { showWelcome(nil) }
        return true
    }

    // MARK: - Flattening

    /// Takes a request. It starts after this returns, so the app that made it isn't kept waiting
    /// while a message is on screen.
    func enqueue(_ folders: [URL]) {
        guard !folders.isEmpty else { return }
        NSApp.activate()  // a question that's already open comes to the front
        // Choosing the same folders again before answering doesn't ask twice.
        guard currentSession?.isAsking(about: folders) != true,
              !pendingRequests.contains(where: { FlattenSession.sameFolders($0, folders) })
        else { return }
        pendingRequests.append(folders)
        DispatchQueue.main.async { [self] in startNextSession() }
    }

    private func startNextSession() {
        guard currentSession == nil, !pendingRequests.isEmpty else { return }
        let session = FlattenSession(folders: pendingRequests.removeFirst()) { [weak self] reports in
            self?.sessionFinished(with: reports)
        }
        currentSession = session
        session.start()
    }

    private func sessionFinished(with reports: [FlattenReport]) {
        currentSession = nil
        if !reports.isEmpty { showResults(reports) }
        startNextSession()
        quitIfIdle()
    }

    private func showResults(_ reports: [FlattenReport]) {
        let controller = ResultsWindowController(reports: reports)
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
            enqueue([folder])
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

    /// The app only runs while it has something to do or show. It looks a moment later, because a
    /// request made while the panel for choosing a folder was open arrives once that has closed.
    /// Only the latest check counts: one held up by a message would run the moment that closes.
    private func quitIfIdle() {
        quitCheck?.cancel()
        let check = DispatchWorkItem { [self] in
            guard currentSession == nil, pendingRequests.isEmpty, resultsWindows.isEmpty, welcomeWindow == nil,
                  !isChoosingFolder
            else { return }
            NSApp.terminate(nil)
        }
        quitCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: check)
    }
}
