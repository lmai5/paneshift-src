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
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy != .prohibited && $0.processIdentifier != getpid() && !$0.isTerminated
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
            .map { app in
                let state = hasWindowsOnAnyDesktop(app, in: allWindows) ? "On another desktop" : "No open windows"
                return WindowInfo(id: 0x8000_0000 | UInt32(app.processIdentifier),
                                  element: AXUIElementCreateApplication(app.processIdentifier), app: app,
                                  title: "\(app.localizedName ?? "App") – \(state)", isMinimized: false, isAppOnly: true)
            }
        return listed + windowless
    }

    /// macOS's own Show Desktop: windows move aside, and doing it again brings them back.
    static func showDesktop() {
        _ = CoreDockSendNotification("com.apple.showdesktop.awake" as CFString, 0)
    }

    /// Activates an app the way clicking its Dock icon does, which usually opens a window.
    /// Finder is the exception: reopening it brings back a window, so it is only brought forward, like ⌘Tab does.
    static func open(_ app: NSRunningApplication) {
        if app.bundleIdentifier == "com.apple.finder" {
            app.activate()
            return
        }
        guard let url = app.bundleURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private static let windowAttributes = [kAXSubroleAttribute, kAXTitleAttribute, kAXMinimizedAttribute] as CFArray

    private static func windows(of app: NSRunningApplication) -> [WindowInfo] {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        // Don't let a hung app stall the switcher.
        AXUIElementSetMessagingTimeout(axApp, 0.2)
        guard let elements: [AXUIElement] = axApp.value(kAXWindowsAttribute) else { return [] }

        return elements.compactMap { element in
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
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    /// After the switcher closes an app's last window, quits the app once it really has none left:
    /// none on any desktop and none minimized. Gives up if a window stays (e.g. a "Save changes?" prompt).
    static func quitWhenWindowless(_ app: NSRunningApplication, attempt: Int = 0) {
        let delays: [TimeInterval] = [0.4, 0.8, 1.5]
        // Menu-bar apps are meant to keep running without windows, and Finder can't quit.
        guard attempt < delays.count, app.activationPolicy == .regular, app.bundleIdentifier != "com.apple.finder" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delays[attempt]) {
            guard !app.isTerminated else { return }
            if hasWindows(app) {
                quitWhenWindowless(app, attempt: attempt + 1)
            } else {
                app.terminate()
            }
        }
    }

    private static func hasWindows(_ app: NSRunningApplication) -> Bool {
        !windows(of: app).isEmpty || hasWindowsOnAnyDesktop(app, in: allWindowInfo())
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
                            do {
                                return (id, try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config))
                            } catch {
                                NSLog("Thumbnails: capturing window \(id) failed: \(error)")
                                return nil
                            }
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
}

extension AXUIElement {
    func value<T>(_ attribute: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success else { return nil }
        return value as? T
    }
}
