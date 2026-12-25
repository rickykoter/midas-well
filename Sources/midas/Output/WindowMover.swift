import AppKit
import ApplicationServices

/// Moves the focused window onto a display, through the Accessibility API.
enum WindowMover {
    /// Moves the frontmost app's focused window to the display, centred and
    /// shrunk to fit its usable area, and prints what it did.
    static func call(to display: CGDirectDisplayID) {
        guard let (window, how) = focusedWindow() else {
            print("call-window: no focused window found")
            return
        }
        if let full: Bool = copy(window, "AXFullScreen"), full {
            print("call-window: the focused window is full screen; left as is")
            return
        }
        let area = usableArea(of: display).insetBy(dx: 8, dy: 8)
        place(window, in: area)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        // Some apps (Chromium ones such as Brave) apply a move or resize a
        // moment later, or not at all on the first try: check again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            place(window, in: area)
            let f = frame(of: window)
            print("call-window: \(how): " + (f.map { String(format: "now at %.0f,%.0f %.0fx%.0f", $0.minX, $0.minY, $0.width, $0.height) } ?? "moved"))
        }
    }

    /// Fits the window into `area` and centres it there. A window that will
    /// not shrink is kept with its top-left corner inside the area.
    private static func place(_ window: AXUIElement, in area: CGRect) {
        guard let size = frame(of: window)?.size else { return }
        let fitted = CGSize(width: min(size.width, area.width), height: min(size.height, area.height))
        // Move first, so the size limits of the target display apply.
        setPosition(window, area.origin)
        if fitted != size { setSize(window, fitted) }
        let now = frame(of: window)?.size ?? fitted
        let x = min(max(area.minX, area.midX - now.width / 2), max(area.minX, area.maxX - now.width))
        let y = min(max(area.minY, area.midY - now.height / 2), max(area.minY, area.maxY - now.height))
        setPosition(window, CGPoint(x: x, y: y))
    }

    /// The window to move, and how it was found. Chromium apps often do not
    /// answer the system-wide "focused application" query, so the frontmost
    /// app is also taken from the on-screen window list.
    private static func focusedWindow() -> (AXUIElement, String)? {
        // These calls run on the loop that also delivers touches: a hung app
        // may hold it for at most half a second per call.
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        if let app: AXUIElement = copy(system, kAXFocusedApplicationAttribute),
           AXUIElementSetMessagingTimeout(app, 0.5) == .success,
           let w: AXUIElement = copy(app, kAXFocusedWindowAttribute) {
            return (w, "focused window")
        }
        guard let front = frontWindow() else { return nil }
        let app = AXUIElementCreateApplication(front.pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        if let w: AXUIElement = copy(app, kAXFocusedWindowAttribute) { return (w, "focused window of the front app") }
        if let w: AXUIElement = copy(app, kAXMainWindowAttribute) { return (w, "main window of the front app") }
        let windows: [AXUIElement] = copy(app, kAXWindowsAttribute) ?? []
        // The AX window whose frame matches the frontmost window on screen.
        if let w = windows.first(where: { frame(of: $0).map { abs($0.minX - front.bounds.minX) < 2 && abs($0.minY - front.bounds.minY) < 2 } ?? false }) {
            return (w, "front window by position")
        }
        return windows.first.map { ($0, "first window of the front app") }
    }

    /// The frontmost normal window on screen: its owner and bounds.
    private static func frontWindow() -> (pid: pid_t, bounds: CGRect)? {
        let me = getpid()
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let b = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: b as CFDictionary),
                  rect.width > 50, rect.height > 50 else { continue }
            return (pid, rect)
        }
        return nil
    }

    /// The display's area without the menu bar and Dock, in global
    /// top-left coordinates (the ones CGDisplayBounds and AX use).
    static func usableArea(of display: CGDirectDisplayID) -> CGRect {
        let bounds = CGDisplayBounds(display)
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[key] as? NSNumber)?.uint32Value == display }),
              let primary = NSScreen.screens.first else { return bounds }
        let v = screen.visibleFrame
        return CGRect(x: v.minX, y: primary.frame.height - v.maxY, width: v.width, height: v.height)
    }

    private static func copy<T>(_ element: AXUIElement, _ attribute: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value else { return nil }
        if T.self == AXUIElement.self {
            guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement) as? T
        }
        return value as? T
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let p: AXValue = copy(window, kAXPositionAttribute), let s: AXValue = copy(window, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p, .cgPoint, &origin), AXValueGetValue(s, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func setPosition(_ window: AXUIElement, _ p: CGPoint) {
        var p = p
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v) }
    }

    private static func setSize(_ window: AXUIElement, _ s: CGSize) {
        var s = s
        if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, v) }
    }
}
