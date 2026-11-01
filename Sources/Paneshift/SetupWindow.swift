import Cocoa

/// Guides the user through granting permissions, refreshing live as they flip toggles in System Settings.
/// Created on demand and released when closed.
final class SetupWindowController: NSWindowController, NSWindowDelegate {
    var wantsPreviews: () -> Bool = { true }
    var onSkipPreviews: (() -> Void)?
    var onRestart: (() -> Void)?
    var onClose: (() -> Void)?

    private let accessibilityRow = PermissionRow(
        symbol: "accessibility",
        title: "Accessibility",
        detail: "Required. Lets Paneshift take over Cmd+Tab and bring the window you pick to the front."
    )
    private let screenRow = PermissionRow(
        symbol: "record.circle",
        title: "Screen Recording",
        detail: "Optional. Shows live previews of your windows. Snapshots stay in memory and are never saved or sent anywhere."
    )
    private let skipButton = NSButton(title: "Skip Previews", target: nil, action: nil)
    private let doneButton = NSButton(title: "Done", target: nil, action: nil)

    private var timer: Timer?
    // macOS shows its own prompt only once; after that, clicking Allow opens System Settings instead.
    private var promptedAccessibility = false
    private var promptedScreenRecording = false

    init() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Paneshift Setup"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        accessibilityRow.allowButton.target = self
        accessibilityRow.allowButton.action = #selector(allowAccessibility)
        screenRow.allowButton.target = self
        screenRow.allowButton.action = #selector(allowScreenRecording)
        skipButton.target = self
        skipButton.action = #selector(skipPreviews)
        doneButton.target = self
        doneButton.action = #selector(done)
        doneButton.keyEquivalent = "\r"

        let content = makeContent()
        window.contentView = content
        refresh()
        content.layoutSubtreeIfNeeded()
        window.setContentSize(content.fittingSize)
        window.center()

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        onClose?()
    }

    private func makeContent() -> NSView {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let title = NSTextField(labelWithString: "Set up Paneshift")
        title.font = .boldSystemFont(ofSize: 20)
        let subtitle = NSTextField(wrappingLabelWithString:
            "Click Allow next to each permission. This window updates on its own once you've turned them on.")
        subtitle.textColor = .secondaryLabelColor
        subtitle.preferredMaxLayoutWidth = 380

        let titles = NSStackView(views: [title, subtitle])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 4
        let header = NSStackView(views: [icon, titles])
        header.spacing = 16
        header.alignment = .centerY

        let quit = NSButton(title: "Quit", target: NSApp, action: #selector(NSApplication.terminate(_:)))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [quit, spacer, skipButton, doneButton])

        let stack = NSStackView(views: [header, accessibilityRow, screenRow, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 20, right: 24)
        stack.widthAnchor.constraint(equalToConstant: 520).isActive = true
        for view in [accessibilityRow, screenRow, footer] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48).isActive = true
        }
        return stack
    }

    private func refresh() {
        let accessibility = AXIsProcessTrusted()
        let screenRecording = Thumbnails.hasPermission
        let previews = wantsPreviews()

        accessibilityRow.update(granted: accessibility)
        screenRow.update(granted: screenRecording)
        screenRow.isHidden = !previews
        skipButton.isHidden = !previews || screenRecording

        // A new Screen Recording grant only takes effect after the app relaunches.
        let needsRestart = previews && !screenRecording && promptedScreenRecording
        doneButton.title = needsRestart ? "Restart to Finish" : "Done"
        doneButton.isEnabled = accessibility
    }

    @objc private func allowAccessibility() {
        if promptedAccessibility {
            openSettings("Privacy_Accessibility")
        } else {
            promptedAccessibility = true
            // Adds the app to the Accessibility list and shows the system prompt.
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
    }

    @objc private func allowScreenRecording() {
        if promptedScreenRecording {
            openSettings("Privacy_ScreenCapture")
        } else {
            promptedScreenRecording = true
            Thumbnails.requestPermission()
        }
        refresh()
    }

    @objc private func skipPreviews() {
        onSkipPreviews?()
        refresh()
    }

    @objc private func done() {
        if doneButton.title == "Restart to Finish" {
            onRestart?()
        } else {
            close()
        }
    }

    private func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

/// One permission: icon, name, explanation, and either an Allow button or a green "Allowed".
private final class PermissionRow: NSView {
    let allowButton = NSButton(title: "Allow…", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "✓ Allowed")

    init(symbol: String, title: String, detail: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1

        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 22, weight: .regular)
        icon.contentTintColor = .controlAccentColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 32).isActive = true

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .boldSystemFont(ofSize: 13)
        let detailLabel = NSTextField(wrappingLabelWithString: detail)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.preferredMaxLayoutWidth = 300

        let text = NSStackView(views: [titleLabel, detailLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)

        status.font = .boldSystemFont(ofSize: 13)
        status.textColor = .systemGreen

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [icon, text, spacer, allowButton, status])
        row.alignment = .centerY
        row.spacing = 14
        // Padding via constraints: a centerY stack doesn't enforce its own top/bottom edgeInsets.
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // Re-resolve the dynamic colors whenever light/dark mode changes.
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
    }

    func update(granted: Bool) {
        allowButton.isHidden = granted
        status.isHidden = !granted
    }
}
