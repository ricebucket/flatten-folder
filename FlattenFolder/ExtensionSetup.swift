import AppKit
import FinderSync

/// Where the app is running from, which decides whether its Finder extension can be set up.
enum AppLocation {
    private static var bundlePath: String { Bundle.main.bundleURL.resolvingSymlinksInPath().path }

    /// In /Applications or ~/Applications, or a folder inside one.
    static var isInApplications: Bool {
        FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
            .contains { bundlePath.hasPrefix($0.resolvingSymlinksInPath().path + "/") }
    }

    /// Somewhere it shouldn't be run from: the disk image it came on (or another read-only volume),
    /// the Downloads folder, or the temporary copy macOS runs a downloaded app from until it has
    /// been moved ("App Translocation").
    static var isTemporary: Bool {
        if bundlePath.contains("/AppTranslocation/") { return true }
        let values = try? Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        if values?.volumeIsReadOnly == true { return true }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)
            .contains { bundlePath.hasPrefix($0.resolvingSymlinksInPath().path + "/") }
    }
}

/// The first time the app runs from Applications, it switches on its Finder extension, as
/// scripts/install.sh does. Only once: if someone turns the extension off later, it stays off.
@MainActor
enum ExtensionSetup {
    private static let doneKey = "TurnedOnFinderExtension"

    /// Calls `changed` once it has tried, so the welcome window can show the new state.
    static func turnOnOnce(changed: @escaping @MainActor () -> Void) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey), AppLocation.isInApplications else { return }
        if FIFinderSyncController.isExtensionEnabled {
            defaults.set(true, forKey: doneKey)
            return
        }
        guard let appex = Bundle.main.builtInPlugInsURL?.appendingPathComponent("FinderExtension.appex"),
              let identifier = Bundle(url: appex)?.bundleIdentifier else { return }
        Task {
            // The same two steps as install.sh: make sure the system knows this copy of the
            // extension, then switch it on.
            await pluginkit(["-a", appex.path])
            await pluginkit(["-e", "use", "-i", identifier])
            var checks = 0
            while !FIFinderSyncController.isExtensionEnabled && checks < 10 {
                try? await Task.sleep(for: .milliseconds(500))
                checks += 1
            }
            // If it didn't take, it tries again next time; meanwhile the welcome window shows how
            // to turn it on by hand.
            if FIFinderSyncController.isExtensionEnabled { defaults.set(true, forKey: doneKey) }
            changed()
        }
    }

    private nonisolated static func pluginkit(_ arguments: [String]) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch { done.resume() }
        }
    }
}
