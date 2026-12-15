import AppKit
import SwiftUI

/// Where the app is running from.
enum AppLocation {
    private static var bundlePath: String { Bundle.main.bundleURL.resolvingSymlinksInPath().path }

    /// Somewhere it shouldn't be run from: the disk image it came on (or another read-only volume),
    /// the Downloads folder, or the temporary copy macOS runs a downloaded app from until it has
    /// been moved ("App Translocation"). Finder's menu item may not work from there.
    static var isTemporary: Bool {
        if bundlePath.contains("/AppTranslocation/") { return true }
        let values = try? Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        if values?.volumeIsReadOnly == true { return true }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)
            .contains { bundlePath.hasPrefix($0.resolvingSymlinksInPath().path + "/") }
    }
}

/// Shown when the app is opened directly: how to use it.
@MainActor
final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    init(chooseFolder: @escaping () -> Void) {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
        window.title = String(localized: "Flatten Folder")
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: WelcomeView(isInTemporaryPlace: AppLocation.isTemporary, chooseFolder: chooseFolder))
        super.init(window: window)
        window.center()
        window.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

struct WelcomeView: View {
    /// Opened from the disk image, Downloads or another place it shouldn't run from.
    let isInTemporaryPlace: Bool
    let chooseFolder: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Flatten Folder")
                        .font(.title2.weight(.semibold))
                    Text("In Finder, right-click one or more folders and choose Flatten Folder.")
                        .foregroundStyle(.secondary)
                }
            }

            if isInTemporaryPlace {
                GroupBox {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Move Flatten Folder into your Applications folder first.")
                                .fontWeight(.medium)
                            Text("Drag it into Applications, then open it from there. Finder’s menu item may not work from where it is now.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(6)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Flattening a folder:")
                    .fontWeight(.medium)
                Label("moves every file in its subfolders directly into it, numbering clashing names like “photo-2.jpg”", systemImage: "arrow.up.doc")
                Label("leaves files already in the folder alone and keeps every modification date", systemImage: "clock")
                Label("moves the emptied subfolders to the Trash, after checking they really are empty", systemImage: "trash")
                Label("always asks first, and lists everything it did afterwards", systemImage: "list.bullet.rectangle")
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)  // wrap long lines instead of cutting them off

            HStack {
                Button("Flatten a Folder…", action: chooseFolder)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(24)
        .frame(width: 560)
    }
}
