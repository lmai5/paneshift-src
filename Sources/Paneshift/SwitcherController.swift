import Cocoa

/// Owns one Cmd+Tab session: the window list, the selection and the overlay.
/// The overlay is released when the session ends; only a size-capped thumbnail cache survives.
final class SwitcherController {
    var showThumbnails = true {
        didSet { if !showThumbnails { clearCache() } }
    }
    /// Called when a mouse click picks a window, so the hotkey session can be ended.
    var onMouseCommit: (() -> Void)?

    private var windows: [WindowInfo] = []
    private var selected = 0
    private var screen: NSScreen?
    /// Built during the show delay, then ordered front when it ends.
    private var panel: SwitcherPanel?
    private var presented = false
    private var pendingWork: [DispatchWorkItem] = []
    private var scrollCapture: DispatchWorkItem?
    private var generation = 0
    private var capturing = false
    private var delayElapsed = false
    private var initialIDs: [CGWindowID] = []
    private var capturedThisSession: Set<CGWindowID> = []
    private var sessionStarted = Date()

    private struct CachedThumbnail {
        let image: NSImage
        let bytes: Int
        let captured: Date
    }

    /// Last snapshot of recently shown windows, so the overlay opens with previews instead of icons popping in.
    private var thumbnailCache: [CGWindowID: CachedThumbnail] = [:]
    private var cacheOrder: [CGWindowID] = []
    private var cacheBytes = 0
    /// Capped by memory rather than count: small tiles have small thumbnails, so many more fit.
    private let cacheByteLimit = 16 << 20
    /// Snapshots newer than this are reused instead of recaptured, e.g. on a quick second Cmd+Tab.
    private let thumbnailMaxAge: TimeInterval = 2

    /// A quick Cmd+Tab flips to the previous window without flashing the overlay, like Windows.
    private let showDelay: TimeInterval = 0.12
    /// Longest the overlay waits for the first previews before showing whatever it has.
    private let maxThumbnailWait: TimeInterval = 0.4

    func start(reverse: Bool) {
        hide()
        let started = Date()
        sessionStarted = started
        // The Desktop tile comes last, like Windows.
        windows = WindowList.current() + [WindowInfo.desktop]
        Benchmark.log("Switcher: listed \(windows.count) windows in \(Self.ms(since: started)) ms")
        // A quick ⌘Tab flips to the next window, but never to the Desktop tile when there's only one window.
        let switchable = windows.filter { !$0.isDesktop }.count
        selected = reverse ? windows.count - 1 : (switchable > 1 ? 1 : 0)
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        else { return }
        self.screen = screen

        // Drop snapshots of windows that no longer exist.
        let ids = Set(windows.map(\.id))
        for id in cacheOrder where !ids.contains(id) { removeFromCache(id) }

        // Only the tiles that fit on screen are captured up front; the rest when scrolled to.
        let visible = SwitcherPanel.visibleCount(windowCount: windows.count, on: screen)
        let page = selected < visible ? windows.prefix(visible) : windows.suffix(visible)
        initialIDs = page.map(\.id)
        captureThumbnails(for: initialIDs, initial: true)

        // Delays count from the key press, not from when listing finished.
        let elapsed = Date().timeIntervalSince(started)
        schedule(after: 0) { [weak self] in self?.buildPanel() }
        schedule(after: showDelay - elapsed) { [weak self] in
            guard let self else { return }
            delayElapsed = true
            if !capturing || hasCachedThumbnails { present() }
        }
        schedule(after: maxThumbnailWait - elapsed) { [weak self] in self?.present() }
    }

    func step(reverse: Bool) {
        guard !windows.isEmpty else { return }
        selected = (selected + (reverse ? windows.count - 1 : 1)) % windows.count
        panel?.select(selected)
    }

    func commit() {
        guard windows.indices.contains(selected) else { return hide() }
        let target = windows[selected]
        hide()
        if target.isDesktop {
            WindowList.showDesktop()
        } else if target.isAppOnly {
            WindowList.open(target.app)
        } else {
            WindowList.focus(target)
        }
    }

    func cancel() {
        hide()
    }

    func closeSelected() {
        // ⌘W only closes windows; quitting a windowless app takes ⌘Q or its ✕, so repeated ⌘W can't quit one by accident.
        guard windows.indices.contains(selected), !windows[selected].isAppOnly, !windows[selected].isDesktop else { return NSSound.beep() }
        close(at: selected)
    }

    /// Quits the selected window's app, like ⌘Q in the native switcher, and keeps the switcher open.
    /// An app with unsaved changes may ask first and stay running; its windows reappear next time.
    func quitSelectedApp() {
        quitApp(at: selected)
    }

    private func quitApp(at index: Int) {
        guard windows.indices.contains(index), !windows[index].isDesktop, WindowList.canQuit(windows[index].app) else { return NSSound.beep() }
        let app = windows[index].app
        guard app.terminate() else { return NSSound.beep() }
        let removed = windows.filter { $0.app.processIdentifier == app.processIdentifier }
        removed.forEach { removeFromCache($0.id) }
        let firstRemoved = windows.firstIndex { $0.app.processIdentifier == app.processIdentifier } ?? index
        windows.removeAll { $0.app.processIdentifier == app.processIdentifier }
        guard !windows.isEmpty else { return hide() }
        selected = min(firstRemoved, windows.count - 1)
        rebuildPanel()
    }

    /// Closes a window and keeps the switcher open on the remaining ones, like Windows.
    /// An app's last window becomes its windowless tile; the app keeps running.
    /// A window with unsaved changes may stay open behind its save prompt; it reappears next time.
    private func close(at index: Int) {
        guard windows.indices.contains(index) else { return }
        let window = windows[index]
        guard !window.isDesktop else { return }
        // A windowless app's ✕ quits it.
        if window.isAppOnly { return quitApp(at: index) }
        guard WindowList.close(window) else { return NSSound.beep() }
        removeFromCache(window.id)
        if window.app.activationPolicy == .regular,
           !windows.contains(where: { $0.id != window.id && $0.app.processIdentifier == window.app.processIdentifier }) {
            windows[index] = WindowList.appOnly(window.app, closing: window.id)
        } else {
            windows.remove(at: index)
        }
        guard !windows.isEmpty else { return hide() }
        selected = min(index, windows.count - 1)
        rebuildPanel()
    }

    /// Re-lays out the tiles after the list changed; the panel stays hidden if it hasn't been shown yet.
    private func rebuildPanel() {
        guard let panel, let screen else { return }
        panel.build(windows, selected: selected, thumbnails: panelThumbnails(), on: screen)
    }

    private var hasCachedThumbnails: Bool {
        let minimized = Set(windows.filter { $0.isMinimized || $0.isAppOnly || $0.isDesktop }.map(\.id))
        return initialIDs.allSatisfy { minimized.contains($0) || thumbnailCache[$0] != nil }
    }

    private func captureThumbnails(for ids: [CGWindowID], initial: Bool) {
        guard let screen, showThumbnails, Thumbnails.hasPermission else { return }
        let now = Date()
        let minimized = Set(windows.filter { $0.isMinimized || $0.isAppOnly || $0.isDesktop }.map(\.id))
        let position = Dictionary(uniqueKeysWithValues: windows.enumerated().map { ($1.id, $0) })
        let ids = ids
            .filter { id in
                !minimized.contains(id) && !capturedThisSession.contains(id)
                    && (thumbnailCache[id].map { now.timeIntervalSince($0.captured) > thumbnailMaxAge } ?? true)
            }
            // Selected tile and its neighbours first, so what you're looking at fills in first.
            .sorted { abs((position[$0] ?? 0) - selected) < abs((position[$1] ?? 0) - selected) }
        guard !ids.isEmpty else { return }
        capturedThisSession.formUnion(ids)
        if initial { capturing = true }

        let session = generation
        let pixelSize = SwitcherPanel.thumbnailPixelSize(windowCount: windows.count, on: screen)
        Thumbnails.capture(ids, maxPixelSize: pixelSize, shouldContinue: { [weak self] in
            self?.generation == session
        }) { [weak self] images in
            guard let self else { return }
            // Keep results even if the session already ended: they warm the cache for next time.
            let fresh = images.mapValues { NSImage(cgImage: $0, size: .zero) }
            for (id, image) in images { cache(fresh[id]!, bytes: image.bytesPerRow * image.height, for: id) }
            Benchmark.log("Thumbnails: \(images.count) captured \(Self.ms(since: now)) ms after start")
            guard generation == session else { return }
            panel?.setThumbnails(fresh)
            // The first batch is enough to show the overlay; later batches fill in.
            if initial && capturing {
                capturing = false
                if delayElapsed { present() }
            }
        }
    }

    /// Cached window previews plus the wallpaper for the Desktop tile.
    private func panelThumbnails() -> [CGWindowID: NSImage] {
        var thumbnails = thumbnailCache.mapValues(\.image)
        if let screen, let wallpaper = wallpaperThumbnail(on: screen) { thumbnails[WindowInfo.desktopID] = wallpaper }
        return thumbnails
    }

    private var wallpaper: (url: URL, image: NSImage)?

    private func wallpaperThumbnail(on screen: NSScreen) -> NSImage? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        if let wallpaper, wallpaper.url == url { return wallpaper.image }
        let size = SwitcherPanel.thumbnailPixelSize(windowCount: windows.count, on: screen)
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height)] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        wallpaper = (url, NSImage(cgImage: image, size: .zero))
        return wallpaper?.image
    }

    private func cache(_ image: NSImage, bytes: Int, for id: CGWindowID) {
        removeFromCache(id)
        thumbnailCache[id] = CachedThumbnail(image: image, bytes: bytes, captured: Date())
        cacheOrder.append(id)
        cacheBytes += bytes
        while cacheBytes > cacheByteLimit, let oldest = cacheOrder.first {
            removeFromCache(oldest)
        }
    }

    private func removeFromCache(_ id: CGWindowID) {
        guard let entry = thumbnailCache.removeValue(forKey: id) else { return }
        cacheBytes -= entry.bytes
        cacheOrder.removeAll { $0 == id }
    }

    private func clearCache() {
        thumbnailCache = [:]
        cacheOrder = []
        cacheBytes = 0
    }

    private func present() {
        guard !presented else { return }
        buildPanel()
        guard let panel else { return }
        panel.orderFrontRegardless()
        presented = true
        Benchmark.log("Switcher: shown \(Self.ms(since: sessionStarted)) ms after ⌘Tab"
            + (!capturing ? "" : hasCachedThumbnails ? " (cached previews)" : " (gave up waiting for previews)"))
    }

    private func buildPanel() {
        guard panel == nil, !windows.isEmpty, let screen else { return }
        let started = Date()
        let panel = SwitcherPanel()
        panel.onClick = { [weak self] index in
            guard let self else { return }
            selected = index
            onMouseCommit?()
            commit()
        }
        panel.onHover = { [weak self] index in
            guard let self, selected != index else { return }
            selected = index
            self.panel?.select(index)
        }
        panel.onCloseWindow = { [weak self] index in self?.close(at: index) }
        panel.onVisibleWindowsChange = { [weak self] ids in
            // Coalesce bursts of scroll events into one capture.
            guard let self else { return }
            scrollCapture?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.captureThumbnails(for: ids, initial: false) }
            scrollCapture = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
        }
        panel.build(windows, selected: selected, thumbnails: panelThumbnails(), on: screen)
        self.panel = panel
        Benchmark.log("Switcher: built panel in \(Self.ms(since: started)) ms")
    }

    private func schedule(after delay: TimeInterval, _ block: @escaping () -> Void) {
        let work = DispatchWorkItem(block: block)
        pendingWork.append(work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func ms(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }

    private func hide() {
        pendingWork.forEach { $0.cancel() }
        pendingWork = []
        scrollCapture?.cancel()
        scrollCapture = nil
        generation += 1
        capturing = false
        delayElapsed = false
        initialIDs = []
        capturedThisSession = []
        panel?.orderOut(nil)
        panel = nil
        presented = false
        windows = []
        screen = nil
    }
}
