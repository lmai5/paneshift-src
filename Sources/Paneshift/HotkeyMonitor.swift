import Cocoa

/// Intercepts Cmd+Tab with an event tap. While disabled, the tap is off and the
/// native macOS app switcher is restored.
final class HotkeyMonitor {
    var onStart: ((_ reverse: Bool) -> Void)?
    var onStep: ((_ reverse: Bool) -> Void)?
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onCloseWindow: (() -> Void)?
    var onQuitApp: (() -> Void)?

    private(set) var isEnabled = false
    private var tap: CFMachPort?
    private var sessionActive = false

    private enum Key {
        static let tab: Int64 = 48
        static let w: Int64 = 13
        static let q: Int64 = 12
        static let escape: Int64 = 53
        static let enter: Int64 = 36
        static let left: Int64 = 123
        static let right: Int64 = 124
        static let down: Int64 = 125
        static let up: Int64 = 126
    }

    /// Returns false if the event tap could not be created (missing Accessibility permission).
    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        if enabled {
            guard tap != nil || createTap(), let tap else {
                Self.setNativeSwitcherEnabled(true)
                isEnabled = false
                return false
            }
            CGEvent.tapEnable(tap: tap, enable: true)
        } else {
            if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
            if sessionActive {
                sessionActive = false
                onCancel?()
            }
        }
        Self.setNativeSwitcherEnabled(!enabled)
        isEnabled = enabled
        return true
    }

    /// Ends the current Cmd+Tab session without committing (e.g. after a mouse click already did).
    func endSession() {
        sessionActive = false
    }

    static func setNativeSwitcherEnabled(_ enabled: Bool) {
        _ = CGSSetSymbolicHotKeyEnabled(SymbolicHotKey.commandTab, enabled)
        _ = CGSSetSymbolicHotKeyEnabled(SymbolicHotKey.commandShiftTab, enabled)
    }

    private func createTap() -> Bool {
        let mask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon!).takeUnretainedValue()
                return monitor.handle(type, event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        self.tap = tap
        return true
    }

    // Runs inside the tap callback: decide quickly, defer real work to the main queue.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if isEnabled, let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass

        case .keyDown:
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            let reverse = event.flags.contains(.maskShift)

            if key == Key.tab && event.flags.contains(.maskCommand) {
                if sessionActive {
                    dispatch { $0.onStep?(reverse) }
                } else {
                    sessionActive = true
                    dispatch { $0.onStart?(reverse) }
                }
                return nil
            }

            guard sessionActive else { return pass }
            switch key {
            case Key.escape:
                sessionActive = false
                dispatch { $0.onCancel?() }
            case Key.enter:
                sessionActive = false
                dispatch { $0.onCommit?() }
            case Key.w:
                dispatch { $0.onCloseWindow?() }
            case Key.q:
                dispatch { $0.onQuitApp?() }
            case Key.left, Key.up:
                dispatch { $0.onStep?(true) }
            case Key.right, Key.down:
                dispatch { $0.onStep?(false) }
            default:
                break
            }
            // Swallow every key while the switcher is open so it doesn't reach the frontmost app.
            return nil

        case .keyUp:
            return sessionActive ? nil : pass

        case .flagsChanged:
            if sessionActive && !event.flags.contains(.maskCommand) {
                sessionActive = false
                dispatch { $0.onCommit?() }
            }
            return pass

        default:
            return pass
        }
    }

    private func dispatch(_ work: @escaping (HotkeyMonitor) -> Void) {
        DispatchQueue.main.async { [weak self] in
            if let self { work(self) }
        }
    }
}
