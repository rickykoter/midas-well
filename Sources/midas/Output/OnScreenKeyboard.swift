import AppKit
import ApplicationServices
import Carbon

/// Shows and hides macOS's on-screen keyboard (the Accessibility Keyboard's
/// viewer) through its Text Input Sources entry, the public route the Input
/// menu's "Show Keyboard Viewer" item uses, then moves it onto the touch
/// screen if it can.
enum OnScreenKeyboard {
    static let sourceID = "com.apple.inputmethod.AssistiveControl"

    private static func source() -> TISInputSource? {
        let query = [kTISPropertyInputSourceID as String: sourceID] as CFDictionary
        return (TISCreateInputSourceList(query, true)?.takeRetainedValue() as? [TISInputSource])?.first
    }

    private static func isSelected(_ s: TISInputSource) -> Bool {
        guard let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceIsSelected) else { return false }
        return Unmanaged<CFBoolean>.fromOpaque(p).takeUnretainedValue() == kCFBooleanTrue
    }

    static var isShown: Bool { source().map(isSelected) ?? false }

    /// Returns false if this macOS has no keyboard viewer input source.
    @discardableResult
    static func toggle(onto display: CGDirectDisplayID?) -> Bool {
        guard let s = source() else {
            print("keyboard: no on-screen keyboard input source (\(sourceID)) on this macOS")
            return false
        }
        set(!isSelected(s), s, onto: display)
        return true
    }

    /// Shows or hides it; false if this macOS has no keyboard viewer.
    @discardableResult
    static func set(shown: Bool, onto display: CGDirectDisplayID?) -> Bool {
        guard let s = source() else { return false }
        if isSelected(s) != shown { set(shown, s, onto: display) }
        return true
    }

    private static func set(_ shown: Bool, _ s: TISInputSource, onto display: CGDirectDisplayID?) {
        if shown {
            TISEnableInputSource(s)
            TISSelectInputSource(s)
            if let display { moveOnto(display, tries: 6) }
        } else {
            TISDeselectInputSource(s)
        }
    }

    /// The keyboard's windows, from the process that draws them.
    static func windows() -> [[String: Any]] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).filter {
            let owner = ($0[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            return owner.contains("assistive") || owner.contains("keyboard viewer")
        }
    }

    /// Puts the keyboard at the bottom centre of the touch screen, unless it is
    /// already on it. The window appears a moment after the select, so this
    /// looks for it a few times.
    private static var warnedNoAccess = false

    private static func moveOnto(_ display: CGDirectDisplayID, tries: Int) {
        // Moving another app's window needs Accessibility; without it the
        // keyboard still shows, where it was last.
        guard AXIsProcessTrusted() else {
            if !warnedNoAccess { print("keyboard: no Accessibility permission, so it stays where macOS puts it") }
            warnedNoAccess = true
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard let info = windows().first,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let b = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let w = b["Width"], let h = b["Height"], let x = b["X"], let y = b["Y"] else {
                if tries > 1 { moveOnto(display, tries: tries - 1) }
                return
            }
            let screen = CGDisplayBounds(display)
            if screen.contains(CGPoint(x: x + w / 2, y: y + h / 2)) { return }
            // The AX window at the same place and size as the CG window.
            let app = AXUIElementCreateApplication(pid)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
                  let ws = value as? [AXUIElement] else { return }
            func frame(_ w: AXUIElement) -> CGRect? {
                var pv: CFTypeRef?, sv: CFTypeRef?
                var p = CGPoint.zero, sz = CGSize.zero
                guard AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &pv) == .success,
                      AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &sv) == .success,
                      let pv, let sv, AXValueGetValue(pv as! AXValue, .cgPoint, &p),
                      AXValueGetValue(sv as! AXValue, .cgSize, &sz) else { return nil }
                return CGRect(origin: p, size: sz)
            }
            let target = CGRect(x: x, y: y, width: w, height: h)
            guard let win = ws.first(where: { f in frame(f).map { abs($0.minX - target.minX) < 3 && abs($0.minY - target.minY) < 3
                && abs($0.width - target.width) < 3 && abs($0.height - target.height) < 3 } ?? false }) else { return }
            var p = CGPoint(x: screen.midX - w / 2, y: screen.maxY - h - 40)
            if let pos = AXValueCreate(.cgPoint, &p) {
                AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, pos)
            }
        }
    }
}
