import ApplicationServices

// Undocumented but long-stable APIs, also used by other window switchers.

/// Maps an Accessibility window element to its CGWindowID.
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Turns system-wide symbolic hotkeys (such as the native Cmd+Tab switcher) on or off.
@_silgen_name("CGSSetSymbolicHotKeyEnabled")
func CGSSetSymbolicHotKeyEnabled(_ hotKey: Int32, _ isEnabled: Bool) -> CGError

@_silgen_name("CGSMainConnectionID")
func CGSMainConnectionID() -> Int32

/// The desktops (Spaces) a window belongs to. Windows apps keep around after closing belong to none.
@_silgen_name("CGSCopySpacesForWindows")
func CGSCopySpacesForWindows(_ connection: Int32, _ mask: Int32, _ windowIDs: CFArray) -> Unmanaged<CFArray>?

/// Mask for CGSCopySpacesForWindows: current and other desktops.
let kCGSAllSpacesMask: Int32 = 7

/// Asks the Dock to perform an action, e.g. "com.apple.showdesktop.awake" for Show Desktop.
@_silgen_name("CoreDockSendNotification")
func CoreDockSendNotification(_ notification: CFString, _ unknown: Int32) -> Int32

enum SymbolicHotKey {
    static let commandTab: Int32 = 1
    static let commandShiftTab: Int32 = 2
}
