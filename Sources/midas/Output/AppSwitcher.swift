import CoreGraphics
import Foundation

/// The Cmd-Tab switcher, driven by key events: Cmd stays down while the
/// fingers do, each step is Tab or Shift-Tab, and releasing Cmd picks the app.
final class AppSwitcher {
    static let shared = AppSwitcher()
    private let source = CGEventSource(stateID: .hidSystemState)
    private(set) var active = false

    private let cmd: CGKeyCode = 55, shift: CGKeyCode = 56, tab: CGKeyCode = 48

    private func key(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        e.flags = flags
        e.post(tap: .cghidEventTap)
    }

    func begin(forward: Bool) {
        if !active {
            key(cmd, true, .maskCommand)
            active = true
        }
        step(forward: forward)
    }

    func step(forward: Bool) {
        guard active else { return }
        if forward {
            key(tab, true, .maskCommand)
            key(tab, false, .maskCommand)
        } else {
            key(shift, true, [.maskCommand, .maskShift])
            key(tab, true, [.maskCommand, .maskShift])
            key(tab, false, [.maskCommand, .maskShift])
            key(shift, false, .maskCommand)
        }
    }

    /// Releases Cmd, which switches to the selected app. Safe to call twice.
    func end() {
        guard active else { return }
        key(cmd, false, [])
        active = false
    }
}
