import Cocoa
import ScreenCaptureKit

struct WindowInfo {
    let id: CGWindowID
    let element: AXUIElement
    let app: NSRunningApplication
    let title: String
    let isMinimized: Bool
    /// A running app with no window here, listed so it can still be opened or quit.
    var isAppOnly = false
    /// The "Desktop" tile: choosing it shows the desktop.
    var isDesktop = false

    static let desktopID: CGWindowID = 0x7FFF_FFFF
    static let desktop = WindowInfo(id: desktopID, element: AXUIElementCreateSystemWide(), app: .current,
                                    title: "Desktop", isMinimized: false, isDesktop: true)
}

enum WindowList {
    /// Windows on the current Space (plus minimized ones), most recently used first.
    static func current() -> [WindowInfo] {
        let zOrder = onScreenZOrder()
        // Menu-bar ("accessory") apps count too: their setup and settings windows are real windows.
        // The subrole filter below skips their menus and popovers.
        // Helper processes such as Safari Web Content are .xpc bundles: they have no windows and
        // don't answer Accessibility, so asking them costs the full timeout.
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy != .prohibited && $0.processIdentifier != getpid() && !$0.isTerminated
                && $0.bundleURL?.pathExtension == "app"
        }

        // Each app answers Accessibility queries on its own thread, so ask them in parallel.
        var perApp = [[WindowInfo]](repeating: [], count: apps.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: apps.count) { i in
            let windows = windows(of: apps[i])
            lock.lock()
            perApp[i] = windows
            lock.unlock()
        }

        // Off-screen windows (minimized, hidden apps) go after visible ones.
        let listed = perApp.joined().enumerated()
            .sorted { (zOrder[$0.element.id] ?? Int.max, $0.offset) < (zOrder[$1.element.id] ?? Int.max, $1.offset) }
            .map(\.element)

        // Dock apps with no window here come last. Menu-bar apps are left out: running windowless is normal for them.
        let withWindows = Set(listed.map(\.app.processIdentifier))
        let allWindows = allWindowInfo()
        let windowless = apps
            .filter { $0.activationPolicy == .regular && !withWindows.contains($0.processIdentifier) }
            .map { appOnly($0, in: allWindows) }
        return listed + windowless
    }

    /// The tile for a running app with no window here. `closing` is a window that is on its way out
    /// and may still be listed for a moment.
    static func appOnly(_ app: NSRunningApplication, in all: [[String: Any]]? = nil, closing: CGWindowID? = nil) -> WindowInfo {
        let others = (all ?? allWindowInfo()).filter { $0[kCGWindowNumber as String] as? CGWindowID != closing }
        let state = hasWindowsOnAnyDesktop(app, in: others) ? "On another desktop" : "No open windows"
        return WindowInfo(id: 0x8000_0000 | UInt32(app.processIdentifier),
                          element: AXUIElementCreateApplication(app.processIdentifier), app: app,
                          title: "\(app.localizedName ?? "App") – \(state)", isMinimized: false, isAppOnly: true)
    }

    /// Finder can't really quit: macOS relaunches it at once.
    static func canQuit(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier != "com.apple.finder"
    }

    /// macOS's own Show Desktop: windows move aside, and doing it again brings them back.
    static func showDesktop() {
        _ = CoreDockSendNotification("com.apple.showdesktop.awake" as CFString, 0)
    }

    /// Brings a windowless app forward without opening a window, like ⌘Tab does.
    /// No "all windows" option: that makes some apps (e.g. Finder) reopen a window.
    static func open(_ app: NSRunningApplication) {
        if app.isHidden { app.unhide() }
        app.activate()
    }

    private static let windowAttributes = [kAXSubroleAttribute, kAXTitleAttribute, kAXMinimizedAttribute] as CFArray

    private static func windows(of app: NSRunningApplication) -> [WindowInfo] {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        // Don't let a hung app stall the switcher.
        AXUIElementSetMessagingTimeout(axApp, 0.2)
        guard let elements: [AXUIElement] = axApp.value(kAXWindowsAttribute) else { return [] }

        return elements.compactMap { element in
            // The timeout is per element: window elements otherwise wait the system default of several seconds.
            AXUIElementSetMessagingTimeout(element, 0.2)
            // One round trip per window instead of one per attribute.
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, windowAttributes, AXCopyMultipleAttributeOptions(), &values) == .success,
                  let values = values as? [Any], values.count == 3 else { return nil }
            let subrole = values[0] as? String
            guard subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole else { return nil }
            var id: CGWindowID = 0
            guard _AXUIElementGetWindow(element, &id) == .success, id != 0 else { return nil }
            return WindowInfo(id: id, element: element, app: app,
                              title: values[1] as? String ?? "", isMinimized: values[2] as? Bool ?? false)
        }
    }

    /// Presses the window's close button. Returns false if it has none (e.g. some minimized or dialog windows).
    static func close(_ window: WindowInfo) -> Bool {
        guard let button: AXUIElement = window.element.value(kAXCloseButtonAttribute) else { return false }
        // Apps that quit with their last window (e.g. Photos) exit before answering, which reports "cannot complete".
        let result = AXUIElementPerformAction(button, kAXPressAction as CFString)
        return result == .success || result == .cannotComplete
    }

    private static func allWindowInfo() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    /// Windows on other desktops aren't listed by Accessibility, so ask which desktop each window is on.
    /// Windows an app keeps around after they're closed belong to none.
    private static func hasWindowsOnAnyDesktop(_ app: NSRunningApplication, in all: [[String: Any]]) -> Bool {
        let connection = CGSMainConnectionID()
        return all.contains { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  info[kCGWindowLayer as String] as? Int == 0,
                  let id = info[kCGWindowNumber as String] as? UInt32 else { return false }
            let spaces = CGSCopySpacesForWindows(connection, kCGSAllSpacesMask, [NSNumber(value: id)] as CFArray)?
                .takeRetainedValue() as? [NSNumber] ?? []
            return !spaces.isEmpty
        }
    }

    static func focus(_ window: WindowInfo) {
        if window.app.isHidden { window.app.unhide() }
        if window.isMinimized {
            AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        let axApp = AXUIElementCreateApplication(window.app.processIdentifier)
        AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    /// Front-to-back position of each on-screen window, which doubles as recency order.
    private static func onScreenZOrder() -> [CGWindowID: Int] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var order: [CGWindowID: Int] = [:]
        for (index, entry) in info.enumerated() {
            if let id = entry[kCGWindowNumber as String] as? CGWindowID { order[id] = index }
        }
        return order
    }
}

enum Thumbnails {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    static func requestPermission() {
        CGRequestScreenCaptureAccess()
        // On macOS 15 the call above doesn't always add the app to the Screen Recording list; a ScreenCaptureKit query does.
        Task.detached { _ = try? await SCShareableContent.current }
    }

    /// Captures small snapshots of the given windows, in order, delivering them in batches.
    /// Batches keep the first previews quick and spread the CPU load; `shouldContinue` stops early.
    static func capture(
        _ ids: [CGWindowID],
        maxPixelSize: CGSize,
        batchSize: Int = 12,
        shouldContinue: @escaping @MainActor () -> Bool,
        handler: @escaping @MainActor ([CGWindowID: CGImage]) -> Void
    ) {
        Task.detached {
            let content: SCShareableContent
            do {
                content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            } catch {
                NSLog("Thumbnails: listing windows failed: \(error)")
                return
            }
            var byID: [CGWindowID: SCWindow] = [:]
            for window in content.windows { byID[window.windowID] = window }
            let targets = ids.compactMap { byID[$0] }.filter { $0.frame.width > 0 && $0.frame.height > 0 }

            for start in stride(from: 0, to: targets.count, by: batchSize) {
                guard await shouldContinue() else { return }
                let batch = targets[start..<min(start + batchSize, targets.count)]
                let images = await withTaskGroup(of: (CGWindowID, CGImage)?.self) { group in
                    for window in batch {
                        let id = window.windowID
                        group.addTask {
                            let size = window.frame.size
                            let scale = min(maxPixelSize.width / size.width, maxPixelSize.height / size.height)
                            let config = SCStreamConfiguration()
                            config.width = max(1, Int(size.width * scale))
                            config.height = max(1, Int(size.height * scale))
                            config.showsCursor = false
                            config.ignoreShadowsSingleWindow = true
                            let filter = SCContentFilter(desktopIndependentWindow: window)
                            guard let image = await captureImage(filter, config) else {
                                return nil
                            }
                            return (id, image)
                        }
                    }
                    var images: [CGWindowID: CGImage] = [:]
                    for await case let (id, image)? in group { images[id] = image }
                    return images
                }
                await handler(images)
            }
        }
    }

    /// Calls the completion-handler form of `captureImage` directly. ScreenCaptureKit sometimes
    /// reports neither an image nor an error (e.g. a window that closed or went off-screen mid-capture);
    /// Swift's generated `async throws` bridge force-unwraps the image in that case and crashes the app.
    private static func captureImage(_ filter: SCContentFilter, _ config: SCStreamConfiguration) async -> CGImage? {
        await withCheckedContinuation { continuation in
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, error in
                if let error { NSLog("Thumbnails: capture failed: \(error)") }
                continuation.resume(returning: image)
            }
        }
    }
}

extension AXUIElement {
    func value<T>(_ attribute: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success else { return nil }
        return value as? T
    }
}
