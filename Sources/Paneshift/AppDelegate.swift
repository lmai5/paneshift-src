import Cocoa
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Keys {
        static let enabled = "enabled"
        static let thumbnails = "showThumbnails"
        static let quitWithLastWindow = "quitAppsWithLastWindow"
    }

    private let defaults = UserDefaults.standard
    private let monitor = HotkeyMonitor()
    private let switcher = SwitcherController()
    private let licensing = Licensing()

    private var statusItem: NSStatusItem!
    private let enabledItem = NSMenuItem(title: "Enable Paneshift", action: #selector(AppDelegate.toggleEnabled), keyEquivalent: "")
    private let setupItem = NSMenuItem(title: "Set Up Permissions…", action: #selector(AppDelegate.showSetup), keyEquivalent: "")
    private let thumbnailsItem = NSMenuItem(title: "Show Window Previews", action: #selector(AppDelegate.toggleThumbnails), keyEquivalent: "")
    private let quitWithLastWindowItem = NSMenuItem(title: "Quit App When Its Last Window Closes", action: #selector(AppDelegate.toggleQuitWithLastWindow), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(AppDelegate.toggleLaunchAtLogin), keyEquivalent: "")
    private let licenseItem = NSMenuItem(title: "License…", action: #selector(AppDelegate.showLicense), keyEquivalent: "")

    private var setupWindow: SetupWindowController?
    private var licenseWindow: LicenseWindowController?
    private var permissionTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: [Keys.enabled: true, Keys.thumbnails: true, Keys.quitWithLastWindow: true])
        switcher.showThumbnails = defaults.bool(forKey: Keys.thumbnails)
        switcher.quitAppsWithLastWindow = defaults.bool(forKey: Keys.quitWithLastWindow)

        monitor.onStart = { [unowned self] reverse in
            // The trial can run out while the app is running.
            guard licensing.isUsable else {
                monitor.endSession()
                applyEnabled()
                return showLicense()
            }
            switcher.start(reverse: reverse)
        }
        monitor.onStep = { [unowned self] in switcher.step(reverse: $0) }
        monitor.onCommit = { [unowned self] in switcher.commit() }
        monitor.onCancel = { [unowned self] in switcher.cancel() }
        monitor.onCloseWindow = { [unowned self] in switcher.closeSelected() }
        monitor.onQuitApp = { [unowned self] in switcher.quitSelectedApp() }
        switcher.onMouseCommit = { [unowned self] in monitor.endSession() }

        buildMenu()
        restoreNativeSwitcherOnSignals()
        Benchmark.install(switcher: switcher)
        applyEnabled()
        if !licensing.isUsable {
            showLicense()
        } else if needsSetup {
            showSetup()
        }
        licensing.recheckIfDue { [weak self] in self?.applyEnabled() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Always hand Cmd+Tab back to macOS on quit.
        monitor.setEnabled(false)
    }

    // MARK: - Enable / disable

    private var needsSetup: Bool {
        (defaults.bool(forKey: Keys.enabled) && !AXIsProcessTrusted())
            || (switcher.showThumbnails && !Thumbnails.hasPermission)
    }

    private func applyEnabled() {
        permissionTimer?.invalidate()
        permissionTimer = nil

        if defaults.bool(forKey: Keys.enabled) && licensing.isUsable {
            if !(AXIsProcessTrusted() && monitor.setEnabled(true)) {
                // Turn on as soon as the user grants Accessibility.
                permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                    if AXIsProcessTrusted() { self?.applyEnabled() }
                }
            }
        } else {
            monitor.setEnabled(false)
        }
        updateMenu()
    }

    @objc private func toggleEnabled() {
        defaults.set(!defaults.bool(forKey: Keys.enabled), forKey: Keys.enabled)
        applyEnabled()
        guard defaults.bool(forKey: Keys.enabled) else { return }
        if !licensing.isUsable {
            showLicense()
        } else if !AXIsProcessTrusted() {
            showSetup()
        }
    }

    @objc private func toggleThumbnails() {
        setThumbnails(!defaults.bool(forKey: Keys.thumbnails))
        if switcher.showThumbnails && !Thumbnails.hasPermission { showSetup() }
    }

    @objc private func toggleQuitWithLastWindow() {
        let quit = !defaults.bool(forKey: Keys.quitWithLastWindow)
        defaults.set(quit, forKey: Keys.quitWithLastWindow)
        switcher.quitAppsWithLastWindow = quit
        updateMenu()
    }

    private func setThumbnails(_ show: Bool) {
        defaults.set(show, forKey: Keys.thumbnails)
        switcher.showThumbnails = show
        updateMenu()
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSLog("Launch at login failed: \(error)")
        }
        updateMenu()
    }

    @objc private func showSetup() {
        if setupWindow == nil {
            let controller = SetupWindowController()
            controller.wantsPreviews = { [unowned self] in switcher.showThumbnails }
            controller.onSkipPreviews = { [unowned self] in setThumbnails(false) }
            controller.onRestart = { [unowned self] in restart() }
            controller.onClose = { [unowned self] in
                setupWindow = nil
                updateMenu()
            }
            setupWindow = controller
        }
        NSApp.activate()
        setupWindow?.showWindow(nil)
    }

    @objc private func showLicense() {
        if licenseWindow == nil {
            let controller = LicenseWindowController(licensing: licensing)
            controller.onActivated = { [unowned self] in
                applyEnabled()
                if needsSetup { showSetup() }
            }
            controller.onClose = { [unowned self] in
                licenseWindow = nil
                updateMenu()
            }
            licenseWindow = controller
        }
        NSApp.activate()
        licenseWindow?.showWindow(nil)
    }

    /// macOS only applies a new Screen Recording grant to a freshly launched process.
    private func restart() {
        // Relaunch after we've exited, so the old instance restoring Cmd+Tab can't race the new one.
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? relaunch.run()
        NSApp.terminate(nil)
    }

    // MARK: - Menu

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "Paneshift")

        let menu = NSMenu()
        menu.delegate = self
        // The on/off switch comes first, in its own section, so it's easy to find.
        enabledItem.target = self
        if #available(macOS 14.4, *) {
            enabledItem.subtitle = "Windows-style ⌘Tab. Turn off for the macOS default."
        } else {
            enabledItem.toolTip = "Windows-style ⌘Tab. Turn off for the macOS default."
        }
        menu.addItem(enabledItem)
        menu.addItem(.separator())
        for item in [setupItem, thumbnailsItem, quitWithLastWindowItem] {
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for item in [loginItem, licenseItem] {
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Paneshift", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateMenu()
    }

    private func updateMenu() {
        setupItem.isHidden = !needsSetup
        enabledItem.state = defaults.bool(forKey: Keys.enabled) ? .on : .off
        thumbnailsItem.state = defaults.bool(forKey: Keys.thumbnails) ? .on : .off
        quitWithLastWindowItem.state = defaults.bool(forKey: Keys.quitWithLastWindow) ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        switch licensing.state {
        case .licensed: licenseItem.title = "License…"
        case .trial(let daysLeft): licenseItem.title = "Free Trial: \(daysLeft) Day\(daysLeft == 1 ? "" : "s") Left – Buy…"
        case .expired: licenseItem.title = "Trial Ended – Buy License…"
        }
        statusItem.button?.appearsDisabled = !monitor.isEnabled
    }

    /// `kill`/Ctrl+C would otherwise skip applicationWillTerminate and leave Cmd+Tab disabled.
    private func restoreNativeSwitcherOnSignals() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }
}
