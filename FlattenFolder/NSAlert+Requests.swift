import AppKit

extension NSAlert {
    /// `runModal()`, except that Finder's requests still arrive while the alert is open: choosing
    /// Flatten Folder again then brings the alert to the front, instead of seeming to do nothing.
    /// They come in through the run loop's default mode, which `runModal()` doesn't run.
    @discardableResult
    func runModalAcceptingRequests() -> NSApplication.ModalResponse {
        layout()
        let session = NSApp.beginModalSession(for: window)
        defer {
            NSApp.endModalSession(session)
            window.orderOut(nil)
        }
        while true {
            let response = NSApp.runModalSession(session)
            guard response == .continue else { return response }
            // Sleeps until the next click, key press or request. The limit is only a safety net.
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.25))
        }
    }
}
