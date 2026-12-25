import ApplicationServices
import AppKit
import CoreGraphics
import Foundation

// MARK: - keyboardtest

func keyboardtest() -> Never {
    var picker = DisplayPicker(query: option("--display") ?? (try? GestureActions())?.display)
    let screen = picker.pick(from: allDisplays(), touchConnected: connectedTouchScreen() != nil)
    let wasShown = OnScreenKeyboard.isShown
    let before = OnScreenKeyboard.windows().count
    print("Showing the on-screen keyboard" + (screen.map { " on \($0.name)" } ?? "") + (wasShown ? " (it was already shown)" : "") + "...")
    guard OnScreenKeyboard.set(shown: true, onto: screen?.id) else {
        print("No on-screen keyboard input source (\(OnScreenKeyboard.sourceID)) on this macOS.")
        exit(1)
    }
    RunLoop.main.run(until: Date().addingTimeInterval(3))
    let shown = OnScreenKeyboard.isShown, windows = OnScreenKeyboard.windows()
    print("Input source selected: \(shown). Keyboard windows on screen: \(windows.count) (before: \(before)).")
    for w in windows {
        print("  \(w[kCGWindowOwnerName as String] ?? "?") at \(w[kCGWindowBounds as String].map { "\($0)" }?.replacingOccurrences(of: "\n", with: " ") ?? "?")")
    }
    if !wasShown {
        print("Hiding it...")
        OnScreenKeyboard.set(shown: false, onto: nil)
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    print("""
    Done. If no keyboard appeared, use the Accessibility Shortcut instead: in System
    Settings > Accessibility > Shortcut, select only Accessibility Keyboard, then set
    "edge-bottom": "option+cmd+f5" in the config.
    """)
    exit(0)
}

// MARK: - pinchtest

/// Zooms in and back out at the pointer, the way a pinch would, so the person
/// can see whether this macOS accepts the magnify events.
func pinchtest() -> Never {
    let keys = flag("--keys")
    let rotate = flag("--rotate")
    let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    if !AXIsProcessTrustedWithOptions(prompt) {
        fail("Posting events needs the Accessibility permission for this terminal (System Settings > Privacy & Security > Accessibility).")
    }
    print("Put the mouse pointer over a map, a photo in Preview or a web page.")
    for n in [3, 2, 1] {
        print("\(n)...")
        Thread.sleep(forTimeInterval: 1)
    }
    let at = CGEvent(source: nil)?.location ?? .zero
    func gesture(_ m: CGFloat) {
        Magnify.post(.began, magnification: 0, at: at)
        for _ in 0..<20 {
            Magnify.post(.changed, magnification: m, at: at)
            Thread.sleep(forTimeInterval: 0.016)
        }
        Magnify.post(.ended, magnification: 0, at: at)
    }
    if rotate {
        func turn(_ degrees: CGFloat) {
            Magnify.postRotation(.began, degrees: 0, at: at)
            for _ in 0..<20 {
                Magnify.postRotation(.changed, degrees: degrees, at: at)
                Thread.sleep(forTimeInterval: 0.016)
            }
            Magnify.postRotation(.ended, degrees: 0, at: at)
        }
        print("Rotating counterclockwise with rotate events (a photo in Preview turns 90 degrees)...")
        turn(4.5)
        Thread.sleep(forTimeInterval: 1.5)
        print("Rotating back...")
        turn(-4.5)
        print("Done.")
        exit(0)
    }
    print(keys ? "Zooming in with cmd+=..." : "Zooming in with magnify events...")
    if keys { GestureActions.zoomIn.post(); GestureActions.zoomIn.post() } else { gesture(0.03) }
    Thread.sleep(forTimeInterval: 1.5)
    print("Zooming back out...")
    if keys { GestureActions.zoomOut.post(); GestureActions.zoomOut.post() } else { gesture(-0.03) }
    print(keys ? "Done." : "Done. If nothing zoomed, try `midas pinchtest --keys`; if that works, set \"pinch\": \"keys\" in the config.")
    exit(0)
}
