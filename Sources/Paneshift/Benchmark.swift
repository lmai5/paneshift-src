import Cocoa

/// Drives the switcher without key presses, to measure performance (e.g. with Scripts/many-windows.swift).
/// Off unless enabled: `defaults write com.paneshift.Paneshift benchmark -bool true`, relaunch,
/// then run `swift Scripts/benchmark.swift`. Sessions are cancelled, never committed, so focus doesn't change.
enum Benchmark {
    static let notification = Notification.Name("com.paneshift.Paneshift.benchmark")

    static let isEnabled = UserDefaults.standard.bool(forKey: "benchmark")

    /// Timing logs, only written in benchmark mode.
    static func log(_ message: @autoclosure () -> String) {
        if isEnabled { NSLog("%@", message()) }
    }

    static func install(switcher: SwitcherController) {
        guard isEnabled else { return }
        _ = DistributedNotificationCenter.default().addObserver(forName: notification, object: nil, queue: .main) { _ in
            run(switcher)
        }
        NSLog("Benchmark: enabled")
    }

    private static func run(_ switcher: SwitcherController) {
        var time: TimeInterval = 0
        func at(_ delay: TimeInterval, _ action: @escaping () -> Void) {
            time += delay
            DispatchQueue.main.asyncAfter(deadline: .now() + time, execute: action)
        }

        at(0) { NSLog("Benchmark: phase 1 (open and close) started") }
        for _ in 0..<5 {
            at(0) { switcher.start(reverse: false) }
            at(0.8) { switcher.cancel() }
            at(0.5) {}
        }
        at(0) { NSLog("Benchmark: phase 2 (Tab through every window) started") }
        for _ in 0..<3 {
            at(0) { switcher.start(reverse: false) }
            at(0.5) {}
            for _ in 0..<100 { at(0.03) { switcher.step(reverse: false) } }
            at(0.6) { switcher.cancel() }
            at(0.5) {}
        }
        at(0) { NSLog("Benchmark: done") }
    }
}
