import Cocoa

/// Borderless, non-activating overlay, so the frontmost app keeps focus while switching.
/// Tiles shrink to fit many windows, down to a readable minimum; past that the grid scrolls.
final class SwitcherPanel: NSPanel {
    var onClick: ((Int) -> Void)?
    var onHover: ((Int) -> Void)?
    var onCloseWindow: ((Int) -> Void)?
    /// Called when scrolling reveals different tiles, so their thumbnails can be captured.
    var onVisibleWindowsChange: (([CGWindowID]) -> Void)?

    private var items: [ItemView] = []
    private var windowIDs: [CGWindowID] = []
    private var scrollView: NSScrollView?

    private static let baseItemSize = NSSize(width: 220, height: 170)
    /// Below this the window titles stop being readable, so we scroll instead of shrinking further.
    private static let minScale: CGFloat = 0.6
    private static let spacing: CGFloat = 8
    private static let margin: CGFloat = 16

    private struct Layout {
        let itemSize: NSSize
        let columns: Int
        let rows: Int
        let visibleRows: Int
    }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        appearance = NSAppearance(named: .darkAqua)
        acceptsMouseMovedEvents = true
    }

    /// Thumbnail size the tiles will use for this many windows, in pixels.
    static func thumbnailPixelSize(windowCount: Int, on screen: NSScreen) -> CGSize {
        let size = ItemView.thumbnailSize(for: layout(count: windowCount, on: screen).itemSize)
        return CGSize(width: size.width * screen.backingScaleFactor, height: size.height * screen.backingScaleFactor)
    }

    /// How many tiles fit on screen without scrolling.
    static func visibleCount(windowCount: Int, on screen: NSScreen) -> Int {
        let layout = layout(count: windowCount, on: screen)
        return min(windowCount, layout.columns * layout.visibleRows)
    }

    private static func layout(count: Int, on screen: NSScreen) -> Layout {
        let maxWidth = screen.visibleFrame.width * 0.9
        let maxHeight = screen.visibleFrame.height * 0.9
        var scale: CGFloat = 1
        while true {
            let item = NSSize(width: (baseItemSize.width * scale).rounded(), height: (baseItemSize.height * scale).rounded())
            let columns = max(1, min(count, Int((maxWidth - margin * 2 + spacing) / (item.width + spacing))))
            let rows = (count + columns - 1) / columns
            let fitRows = max(1, Int((maxHeight - margin * 2 + spacing) / (item.height + spacing)))
            if rows <= fitRows || scale <= minScale {
                return Layout(itemSize: item, columns: columns, rows: rows, visibleRows: min(rows, fitRows))
            }
            scale = max(minScale, scale * 0.85)
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(_ windows: [WindowInfo], selected: Int, thumbnails: [CGWindowID: NSImage], on screen: NSScreen) {
        build(windows, selected: selected, thumbnails: thumbnails, on: screen)
        orderFrontRegardless()
    }

    /// Lays out the tiles without showing the panel, so it can be built while the show delay runs.
    func build(_ windows: [WindowInfo], selected: Int, thumbnails: [CGWindowID: NSImage], on screen: NSScreen) {
        let layout = Self.layout(count: windows.count, on: screen)
        let item = layout.itemSize, spacing = Self.spacing, margin = Self.margin
        let width = CGFloat(layout.columns) * (item.width + spacing) - spacing + margin * 2
        let height = { (rows: Int) in CGFloat(rows) * (item.height + spacing) - spacing + margin * 2 }
        let size = NSSize(width: width, height: height(layout.visibleRows))
        // Size the panel first, so the scroll view lays out (and scrolls to the selection) at its real size.
        let visible = screen.visibleFrame
        setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                        width: size.width, height: size.height), display: false)

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow
        background.maskImage = Self.roundedMask(radius: 14)
        contentView = background

        let scrollView = NSScrollView(frame: background.bounds)
        scrollView.autoresizingMask = [.width, .height]
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = layout.rows > layout.visibleRows
        scrollView.scrollerStyle = .overlay
        let document = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: height(layout.rows)))
        scrollView.documentView = document
        background.addSubview(scrollView)
        self.scrollView = scrollView

        items = windows.enumerated().map { index, window in
            let row = index / layout.columns
            let column = index % layout.columns
            // Center the last, partially filled row.
            let inRow = row == layout.rows - 1 ? windows.count - row * layout.columns : layout.columns
            let offset = CGFloat(layout.columns - inRow) * (item.width + spacing) / 2
            let view = ItemView(window: window, size: item)
            if let thumbnail = thumbnails[window.id] { view.setThumbnail(thumbnail) }
            view.setFrameOrigin(NSPoint(x: margin + offset + CGFloat(column) * (item.width + spacing),
                                        y: margin + CGFloat(row) * (item.height + spacing)))
            view.onClick = { [weak self] in self?.onClick?(index) }
            view.onHover = { [weak self] in self?.onHover?(index) }
            view.onClose = { [weak self] in self?.onCloseWindow?(index) }
            document.addSubview(view)
            return view
        }
        windowIDs = windows.map(\.id)
        select(selected)

        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    func select(_ index: Int) {
        guard items.indices.contains(index) else { return }
        for (i, item) in items.enumerated() { item.isSelected = i == index }
        // Keep the selection on screen when Tab moves past the visible rows.
        let item = items[index]
        item.scrollToVisible(item.bounds.insetBy(dx: 0, dy: -Self.margin))
    }

    func setThumbnails(_ thumbnails: [CGWindowID: NSImage]) {
        for (id, item) in zip(windowIDs, items) {
            if let thumbnail = thumbnails[id] { item.setThumbnail(thumbnail) }
        }
    }

    func visibleWindowIDs() -> [CGWindowID] {
        guard let visibleRect = scrollView?.documentVisibleRect else { return windowIDs }
        return zip(windowIDs, items).filter { $0.1.frame.intersects(visibleRect) }.map(\.0)
    }

    @objc private func scrolled() {
        onVisibleWindowsChange?(visibleWindowIDs())
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.set()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Top-to-bottom coordinates, so the first row sits at the top of the scrollable grid.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One tile: thumbnail (or large app icon) with the app icon and window title underneath.
private final class ItemView: NSView {
    var onClick: (() -> Void)?
    var onHover: (() -> Void)?
    var onClose: (() -> Void)?

    private static let padding: CGFloat = 8
    private static let labelHeight: CGFloat = 22
    private static let closeSize: CGFloat = 22
    private let thumbnail = NSImageView()
    private var canClose = true
    private let closeBadge = CloseBadge(frame: NSRect(x: 0, y: 0, width: closeSize, height: closeSize))

    static func thumbnailSize(for size: NSSize) -> NSSize {
        NSSize(width: size.width - padding * 2, height: size.height - padding * 2 - labelHeight - 6)
    }

    init(window: WindowInfo, size: NSSize) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = 10

        // Header row above the preview, like Windows: app icon, title, and ✕ at the far right.
        let padding = Self.padding, labelHeight = Self.labelHeight, closeSize = Self.closeSize
        let headerY = size.height - padding - labelHeight
        let icon = NSImageView(frame: NSRect(x: padding, y: headerY + 1, width: labelHeight - 2, height: labelHeight - 2))
        if window.isDesktop {
            icon.image = NSImage(systemSymbolName: "menubar.dock.rectangle", accessibilityDescription: "Desktop")
            icon.contentTintColor = .white
        } else {
            icon.image = window.app.icon
        }
        addSubview(icon)

        let title = window.title.isEmpty ? (window.app.localizedName ?? "") : window.title
        let label = NSTextField(labelWithString: title)
        label.frame = NSRect(x: padding + labelHeight + 6, y: headerY + 1,
                             width: size.width - padding * 2 - labelHeight - 6 - closeSize - 4, height: labelHeight - 2)
        label.font = .systemFont(ofSize: 13)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)

        thumbnail.frame = NSRect(origin: NSPoint(x: padding, y: padding), size: Self.thumbnailSize(for: size))
        thumbnail.imageScaling = .scaleProportionallyDown
        // Large app icon until (or instead of) a real thumbnail.
        if let appIcon = window.app.icon?.copy() as? NSImage {
            let side = min(64, thumbnail.frame.height)
            appIcon.size = NSSize(width: side, height: side)
            thumbnail.image = appIcon
        }
        if window.isMinimized { thumbnail.alphaValue = 0.6 }
        if window.isAppOnly { thumbnail.alphaValue = 0.4 }
        addSubview(thumbnail)

        // ✕ at the end of the title row, shown on the selected (= hovered) tile like Windows.
        closeBadge.setFrameOrigin(NSPoint(x: size.width - padding - closeSize, y: headerY))
        closeBadge.isHidden = true
        canClose = !window.isDesktop && !(window.isAppOnly && !WindowList.canQuit(window.app))
        closeBadge.onClick = { [weak self] in self?.onClose?() }
        if window.isAppOnly { closeBadge.toolTip = "Quit App (Q)" }
        addSubview(closeBadge)

        // Only real mouse movement selects a tile, not the panel appearing under a resting pointer.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var isSelected = false {
        didSet {
            layer?.backgroundColor = isSelected ? NSColor.white.withAlphaComponent(0.15).cgColor : nil
            layer?.borderWidth = isSelected ? 2 : 0
            layer?.borderColor = NSColor.controlAccentColor.cgColor
            closeBadge.isHidden = !isSelected || !canClose
        }
    }

    func setThumbnail(_ image: NSImage) {
        thumbnail.image = image
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?()
    }

    override func mouseMoved(with event: NSEvent) {
        if !isSelected { onHover?() }
    }
}

/// Round ✕ button. A plain view rather than NSButton, so the first click works in the non-activating panel.
private final class CloseBadge: NSView {
    var onClick: (() -> Void)?
    private var isHovered = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        toolTip = "Close Window (W)"
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            NSColor.systemRed.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        }
        NSColor.white.setStroke()
        let cross = NSBezierPath()
        let inset = bounds.insetBy(dx: 7.5, dy: 7.5)
        cross.move(to: NSPoint(x: inset.minX, y: inset.minY))
        cross.line(to: NSPoint(x: inset.maxX, y: inset.maxY))
        cross.move(to: NSPoint(x: inset.minX, y: inset.maxY))
        cross.line(to: NSPoint(x: inset.maxX, y: inset.minY))
        cross.lineWidth = 1.8
        cross.lineCapStyle = .round
        cross.stroke()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
}
