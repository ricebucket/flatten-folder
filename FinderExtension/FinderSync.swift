import Cocoa
import FinderSync
import FlattenCore
import os

private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "FlattenFolder.FinderExtension", category: "menu")

/// Adds “Flatten Folder…” to Finder's context menu when exactly one folder is selected.
///
/// The extension is sandboxed and never touches files itself: it hands the folder to the
/// containing app, which asks the user to confirm before doing anything.
final class FinderSync: FIFinderSync {
    private var volumeObservers: [NSObjectProtocol] = []

    override init() {
        super.init()
        updateMonitoredFolders()
        let center = NSWorkspace.shared.notificationCenter
        // A renamed volume moves to a new path in /Volumes.
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            volumeObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.updateMonitoredFolders()
            })
        }
    }

    /// Finder only consults an extension about items inside the folders it monitors, so monitor
    /// the startup disk and every mounted volume.
    private func updateMonitoredFolders() {
        var folders: Set<URL> = [URL(fileURLWithPath: "/", isDirectory: true)]
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        folders.formUnion(volumes)
        FIFinderSyncController.default().directoryURLs = folders
        log.debug("Monitoring \(folders.count, privacy: .public) locations")
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        // Only the menu for selected items: not the window background, sidebar or toolbar.
        guard menuKind == .contextualMenuForItems, selectedFolder() != nil else { return nil }
        let menu = NSMenu(title: "")
        let item = NSMenuItem(title: String(localized: "Flatten Folder…"), action: #selector(flattenFolder(_:)), keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "rectangle.compress.vertical", accessibilityDescription: nil)
        menu.addItem(item)
        return menu
    }

    /// The selection, if it is exactly one plain folder (not a file, package or link) in a place
    /// that may be flattened.
    private func selectedFolder() -> URL? {
        guard let items = FIFinderSyncController.default().selectedItemURLs(), items.count == 1,
              let folder = items.first else { return nil }
        // Lenient: inside privacy-protected folders the sandbox may not be able to read metadata;
        // the app checks again, strictly, before doing anything.
        let verdict = FolderEligibility.check(folder, lenient: true)
        if case .ineligible(let reason) = verdict {
            log.debug("Not offering Flatten: \(reason, privacy: .public)")
            return nil
        }
        return folder
    }

    @IBAction func flattenFolder(_ sender: AnyObject?) {
        guard let folder = selectedFolder(), let request = FlattenRequest.url(for: folder) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        guard let app = containingApp() else {
            NSWorkspace.shared.open(request)
            return
        }
        // Open the request with our own app rather than whichever copy Launch Services prefers.
        NSWorkspace.shared.open([request], withApplicationAt: app, configuration: configuration) { _, error in
            if let error {
                log.error("Couldn’t open the app directly: \(error.localizedDescription, privacy: .public)")
                NSWorkspace.shared.open(request)
            }
        }
    }

    /// …/Flatten Folder.app/Contents/PlugIns/FinderExtension.appex → …/Flatten Folder.app
    private func containingApp() -> URL? {
        let app = Bundle.main.bundleURL
            .deletingLastPathComponent()  // PlugIns
            .deletingLastPathComponent()  // Contents
            .deletingLastPathComponent()  // Flatten Folder.app
        return app.pathExtension == "app" ? app : nil
    }
}
