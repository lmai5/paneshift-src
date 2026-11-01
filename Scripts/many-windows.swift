// Opens many numbered, colored windows for testing the switcher.
// Usage: swift Scripts/many-windows.swift [count=60]
// Quit with Cmd+Q (while it's frontmost) or Ctrl+C in the terminal; all its windows close.
import AppKit

let count = Int(CommandLine.arguments.dropFirst().first ?? "") ?? 60
let app = NSApplication.shared
app.setActivationPolicy(.regular)

let menu = NSMenu()
let appItem = NSMenuItem()
appItem.submenu = NSMenu()
appItem.submenu!.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
menu.addItem(appItem)
app.mainMenu = menu

let visible = NSScreen.main!.visibleFrame
var windows: [NSWindow] = []
for i in 0..<count {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 280),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
    window.title = "Test Window \(i + 1)"
    window.isReleasedWhenClosed = false
    // Distinct hue per window so thumbnails are easy to tell apart.
    window.backgroundColor = NSColor(hue: CGFloat(i) / CGFloat(max(count, 1)), saturation: 0.55, brightness: 0.9, alpha: 1)

    let label = NSTextField(labelWithString: "\(i + 1)")
    label.font = .boldSystemFont(ofSize: 96)
    label.textColor = .white
    label.sizeToFit()
    label.frame.origin = NSPoint(x: (420 - label.frame.width) / 2, y: (280 - label.frame.height) / 2)
    label.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
    window.contentView!.addSubview(label)

    // Cascade across the screen.
    let step = 24.0
    let perColumn = max(1, Int((visible.height - 280) / step))
    window.setFrameTopLeftPoint(NSPoint(x: visible.minX + 20 + Double(i / perColumn) * 120 + Double(i % perColumn) * step,
                                        y: visible.maxY - 20 - Double(i % perColumn) * step))
    window.orderFront(nil)
    windows.append(window)
}

signal(SIGINT) { _ in exit(0) }
app.activate()
print("Opened \(count) windows. Press Cmd+Q in the app or Ctrl+C here to close them.")
app.run()
