import Cocoa

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == CmdTabWatchdog.flag {
    CmdTabWatchdog.run(watching: pid_t(CommandLine.arguments[2]) ?? 0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
