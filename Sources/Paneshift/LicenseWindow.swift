import Cocoa

/// Shows the trial status and lets the user buy or enter a license key.
/// Created on demand and released when closed.
final class LicenseWindowController: NSWindowController, NSWindowDelegate {
    var onActivated: (() -> Void)?
    var onClose: (() -> Void)?

    /// Shown on the buy button; the actual price is set in Lemon Squeezy.
    static let priceLabel = "$1.99"

    private let licensing: Licensing
    private let status = NSTextField(wrappingLabelWithString: "")
    private let keyField = NSTextField()
    private let message = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let activateButton = NSButton(title: "Activate", target: nil, action: nil)
    private let buyButton = NSButton(title: "Buy License – \(priceLabel)", target: nil, action: nil)
    private let entry = NSStackView()

    init(licensing: Licensing) {
        self.licensing = licensing
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Paneshift License"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        activateButton.target = self
        activateButton.action = #selector(activate)
        activateButton.keyEquivalent = "\r"
        buyButton.target = self
        buyButton.action = #selector(buy)

        let content = makeContent()
        window.contentView = content
        refresh()
        content.layoutSubtreeIfNeeded()
        window.setContentSize(content.fittingSize)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    private func makeContent() -> NSView {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let title = NSTextField(labelWithString: "Paneshift")
        title.font = .boldSystemFont(ofSize: 20)
        status.textColor = .secondaryLabelColor
        status.preferredMaxLayoutWidth = 330

        let titles = NSStackView(views: [title, status])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 4
        let header = NSStackView(views: [icon, titles])
        header.spacing = 16
        header.alignment = .centerY

        keyField.placeholderString = "License key from your purchase email"
        keyField.translatesAutoresizingMaskIntoConstraints = false
        keyField.widthAnchor.constraint(equalToConstant: 300).isActive = true
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let keyRow = NSStackView(views: [keyField, activateButton, spinner])
        keyRow.alignment = .centerY

        message.font = .systemFont(ofSize: 12)
        message.textColor = .systemRed
        message.preferredMaxLayoutWidth = 420

        entry.setViews([keyRow, message], in: .leading)
        entry.orientation = .vertical
        entry.alignment = .leading
        entry.spacing = 6

        let close = NSButton(title: "Close", target: self, action: #selector(closeWindow))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [close, spacer, buyButton])

        let stack = NSStackView(views: [header, entry, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 20, right: 24)
        stack.widthAnchor.constraint(equalToConstant: 480).isActive = true
        footer.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48).isActive = true
        return stack
    }

    private func refresh() {
        switch licensing.state {
        case .licensed:
            status.stringValue = "Licensed. Thank you for supporting Paneshift!"
        case .trial(let daysLeft):
            status.stringValue = "Free trial: \(daysLeft) day\(daysLeft == 1 ? "" : "s") left. Buy a license once to keep using Windows-style Cmd+Tab."
        case .expired:
            status.stringValue = "Your free trial has ended, so Cmd+Tab is back to the macOS default. Buy a license to turn Paneshift back on."
        }
        let licensed = licensing.state == .licensed
        entry.isHidden = licensed
        buyButton.isHidden = licensed
        message.isHidden = message.stringValue.isEmpty
    }

    @objc private func activate() {
        let key = keyField.stringValue
        guard !key.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        activateButton.isEnabled = false
        spinner.startAnimation(nil)
        message.stringValue = ""
        refresh()
        licensing.activate(key) { [weak self] error in
            guard let self else { return }
            spinner.stopAnimation(nil)
            activateButton.isEnabled = true
            message.stringValue = error ?? ""
            refresh()
            if error == nil { onActivated?() }
        }
    }

    @objc private func buy() {
        NSWorkspace.shared.open(Licensing.purchaseURL)
    }

    @objc private func closeWindow() {
        close()
    }
}
