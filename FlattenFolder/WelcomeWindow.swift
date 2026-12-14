import AppKit
import FinderSync
import SwiftUI

@MainActor
final class WelcomeModel: ObservableObject {
    @Published var extensionEnabled = FIFinderSyncController.isExtensionEnabled
    /// Opened from the disk image, Downloads or another place it shouldn't run from.
    let isInTemporaryPlace = AppLocation.isTemporary

    func refresh() {
        extensionEnabled = FIFinderSyncController.isExtensionEnabled
    }
}

/// Shown when the app is opened directly: how to use it, and whether the Finder extension is on.
@MainActor
final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let model: WelcomeModel

    init(chooseFolder: @escaping () -> Void) {
        let model = WelcomeModel()
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
        window.title = String(localized: "Flatten Folder")
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: WelcomeView(model: model, chooseFolder: chooseFolder))
        self.model = model
        super.init(window: window)
        window.center()
        window.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    /// Shows whether the Finder extension is on now, e.g. after the app has switched it on.
    func refreshStatus() {
        model.refresh()
    }
}

struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel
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
                    Text("In Finder, right-click a folder and choose Flatten Folder….")
                        .foregroundStyle(.secondary)
                }
            }

            if model.isInTemporaryPlace {
                GroupBox {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Move Flatten Folder into your Applications folder first.")
                                .fontWeight(.medium)
                            Text("Drag it into Applications, then open it from there. Its Finder extension may not work from where it is now.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(6)
                }
            } else {
                extensionStatus
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Flattening a folder:")
                    .fontWeight(.medium)
                Label("moves every file in its subfolders directly into it, naming clashes like “photo-2.jpg”", systemImage: "arrow.up.doc")
                Label("leaves files already in the folder alone and keeps every modification date", systemImage: "clock")
                Label("moves the emptied subfolders to the Trash, after checking they really are empty", systemImage: "trash")
                Label("always asks first, and lists everything it did afterwards", systemImage: "list.bullet.rectangle")
            }
            .font(.callout)

            HStack {
                Button("Flatten a Folder…", action: chooseFolder)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(24)
        .frame(width: 560)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh()
        }
    }

    private var extensionStatus: some View {
        GroupBox {
            HStack(spacing: 10) {
                Image(systemName: model.extensionEnabled ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(model.extensionEnabled ? Color.green : Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    (model.extensionEnabled ? Text("The Finder extension is on.") : Text("The Finder extension is off."))
                        .fontWeight(.medium)
                    if !model.extensionEnabled {
                        Text("Turn on “Flatten Folder” in System Settings › General › Login Items & Extensions.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Extension Settings…") {
                    FIFinderSyncController.showExtensionManagementInterface()
                }
            }
            .padding(6)
        }
    }
}
