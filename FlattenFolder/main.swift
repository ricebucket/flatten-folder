import AppKit

// A plain AppKit app with no storyboard; the menu bar is built in code (MainMenu.swift).
// Top-level code runs on the main thread, which is what `assumeIsolated` asserts.
MainActor.assumeIsolated {
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.run()
}
