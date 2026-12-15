import AppKit
import SwiftUI

@MainActor
final class ProgressModel: ObservableObject {
    @Published var title: String
    @Published var detail = ""
    /// nil shows an indeterminate bar.
    @Published var fraction: Double?
    @Published var buttonTitle: String
    @Published var buttonEnabled = true
    let onButton: () -> Void

    init(title: String, buttonTitle: String, onButton: @escaping () -> Void) {
        self.title = title
        self.buttonTitle = buttonTitle
        self.onButton = onButton
    }
}

/// A small window with a progress bar and a Cancel/Stop button.
@MainActor
final class ProgressWindowController: NSWindowController {
    private let model: ProgressModel
    private var pendingShow: DispatchWorkItem?
    private var isFinished = false

    init(title: String, buttonTitle: String, onButton: @escaping () -> Void) {
        model = ProgressModel(title: title, buttonTitle: buttonTitle, onButton: onButton)
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.title = String(localized: "Flatten Folder")
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: ProgressPanel(model: model))
        super.init(window: window)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show() {
        guard !isFinished else { return }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func show(after delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in self?.show() }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    override func close() {
        isFinished = true
        pendingShow?.cancel()
        super.close()
    }

    func update(detail: String, fraction: Double?) {
        model.detail = detail
        model.fraction = fraction
    }

    func update(title: String) {
        model.title = title
    }

    func disableButton() {
        model.buttonEnabled = false
    }

    func enableButton() {
        model.buttonEnabled = true
    }
}

struct ProgressPanel: View {
    @ObservedObject var model: ProgressModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.title)
                .font(.headline)
            if let fraction = model.fraction {
                ProgressView(value: fraction)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
            }
            Text(model.detail.isEmpty ? " " : model.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack {
                Spacer()
                Button(model.buttonTitle, action: model.onButton)
                    .keyboardShortcut(.cancelAction)
                    .disabled(!model.buttonEnabled)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
