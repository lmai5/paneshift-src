import Foundation

/// The native Cmd+Tab switcher is turned off in the WindowServer, so it stays off if Paneshift dies
/// without running its quit code (a crash, Force Quit, `kill -9`). A tiny copy of our own executable
/// waits for the app to exit, however it exits, and hands Cmd+Tab back to macOS.
enum CmdTabWatchdog {
    static let flag = "--cmdtab-watchdog"

    /// Called by the app at launch.
    static func launch() {
        guard let executable = Bundle.main.executableURL else { return }
        let process = Process()
        process.executableURL = executable
        process.arguments = [flag, String(getpid())]
        do {
            try process.run()
        } catch {
            NSLog("Cmd+Tab watchdog failed to start: \(error)")
        }
    }

    /// Entry point of the watchdog process. Never returns.
    static func run(watching pid: pid_t) -> Never {
        guard pid > 1 else { exit(1) }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { restoreAndExit() }
        source.resume()
        // The app may already be gone before the source was set up.
        if kill(pid, 0) != 0 && errno == ESRCH { restoreAndExit() }
        dispatchMain()
    }

    private static func restoreAndExit() -> Never {
        HotkeyMonitor.setNativeSwitcherEnabled(true)
        exit(0)
    }
}
