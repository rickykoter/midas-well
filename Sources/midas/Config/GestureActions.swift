import AppKit
import CoreGraphics
import Foundation

/// Gesture name to action, loaded from a JSON file:
///
///     {
///       "edgeMargin": 0.025,
///       "gestures": { "three-tap": "option+space", "edge-right": "shell: open -a Notes" }
///     }
///
/// Gestures missing from the file keep their defaults; "none" turns one off.
final class GestureActions {
    static let gestureNames: [String] = {
        var names: [String] = []
        for n in ["three", "four", "five"] {
            names += ["\(n)-swipe-left", "\(n)-swipe-right", "\(n)-swipe-up", "\(n)-swipe-down", "\(n)-tap"]
        }
        return names + ["edge-left", "edge-right", "edge-top", "edge-bottom"]
    }()

    static let defaults: [String: String] = [
        "three-swipe-right": "app-switcher",     // cmd+tab, then slide to pick
        "three-swipe-left": "app-switcher",      // cmd+shift+tab, then slide to pick
        "three-swipe-up": "ctrl+up",             // Mission Control
        "three-swipe-down": "ctrl+down",         // App Exposé
        "three-tap": "cmd+space",                // Spotlight
        "four-tap": "call-window",               // bring the focused window to the touch screen
        "four-swipe-left": "ctrl+right",         // next Space
        "four-swipe-right": "ctrl+left",         // previous Space
        "edge-left": "app-switcher",
        "edge-right": "cmd+space",
        "edge-top": "ctrl+up",
        "edge-bottom": "keyboard",               // the on-screen keyboard
    ]

    private(set) var actions: [String: Action] = [:]
    /// Per-app overrides: app (bundle ID or name, lowercased) to gesture to
    /// action; a nil action is "none" for that app.
    private(set) var appActions: [String: [String: Action?]] = [:]
    /// The touch screen's display, by ID or part of its name; nil picks the
    /// only external one.
    var display: String?
    /// The display `call-window` moves windows to: the touch screen.
    var touchDisplay: CGDirectDisplayID?
    var edgeMargin: CGFloat = 0.025
    /// Scroll distance multiplier; negative reverses the direction.
    var scrollScale: CGFloat = 1
    /// Sideways travel, in points, per step through the app switcher.
    var switcherStep: CGFloat = 100
    /// Momentum: velocity kept per millisecond (0 turns momentum off), the
    /// slowest release that coasts, and the centroid smoothing weight.
    var momentumDeceleration: CGFloat = 0.996
    var minFlingSpeed: CGFloat = 300
    var scrollSmoothing: CGFloat = 0.6
    /// Seconds after the first touch in which more fingers still count.
    var landingWindow: Double = 0.06
    /// Tuning the bench can sweep: see `EngineSettings`.
    var holdDelay: Double = 0.25
    var slop: CGFloat = 5
    var liftEcho: Double = 0
    var maxStep: CGFloat = 120
    var swipeDistance: CGFloat = 60
    /// One finger moving scrolls; touch and hold first to drag.
    var oneFingerScroll = true
    /// The stretch before the lift the fling speed is fitted over, in
    /// seconds (0 = the older average over 0.1 s).
    var flingFitWindow: Double = 0.03
    /// What a two-finger pinch does: "magnify", "keys" or "none".
    var pinch = PinchMode.magnify
    /// Change in finger spacing, in points, that starts a pinch.
    var pinchDistance: CGFloat = 18
    /// With "keys": the zoom, as a scale factor, that each key press stands for.
    var pinchKeyStep: CGFloat = 1.2
    /// Put the mouse pointer back where it was once the fingers lift.
    var returnPointer = true
    /// Seconds after the lift before the pointer goes back (or shows again).
    var returnPointerDelay: Double = 0.6
    /// Hide the pointer while a touch is using it.
    var hideCursor = true
    /// A ripple where a click lands, and a fading streak behind moving fingers.
    var touchFeedback = true
    /// Twisting two fingers rotates (photos, maps); how far they must move
    /// around each other, in points, to start.
    var rotate = true
    var rotateDistance: CGFloat = 24
    /// Seconds a still finger is held for a right click; 0 turns it off
    /// (holding then presses the button, as press and hold).
    var longPressRightClick: Double = 0.7
    static let zoomIn = try! KeyCombo("cmd+=")
    static let zoomOut = try! KeyCombo("cmd+-")
    let path: String
    let fileExists: Bool

    /// The defaults alone, without a config file.
    static var standard: GestureActions { try! GestureActions(path: "") }

    init(path: String = ConfigFile.defaultPath) throws {
        self.path = path
        var table = GestureActions.defaults
        var appTable: [String: [String: String]] = [:]
        fileExists = FileManager.default.fileExists(atPath: path)
        if fileExists {
            let json = try ConfigFile.read(path)
            // A setting that is missing keeps its default; one out of range
            // is brought into it.
            func number(_ key: String, _ range: ClosedRange<Double>, _ set: (Double) -> Void) {
                guard let n = json[key] as? NSNumber else { return }
                set(min(range.upperBound, max(range.lowerBound, n.doubleValue)))
            }
            func bool(_ key: String, _ set: (Bool) -> Void) {
                if let b = json[key] as? Bool { set(b) }
            }
            if let d = json["display"] {
                guard let name = (d as? String) ?? (d as? NSNumber)?.stringValue, !name.isEmpty else {
                    throw ConfigError(description: "\(path): \"display\" must be part of a display's name, or its ID")
                }
                display = name
            }
            number("edgeMargin", 0...0.5) { edgeMargin = $0 }
            number("scrollScale", -20...20) { scrollScale = $0 }
            number("switcherStep", 10...2000) { switcherStep = $0 }
            number("minFlingSpeed", 0...100_000) { minFlingSpeed = $0 }
            number("scrollSmoothing", 0.1...1) { scrollSmoothing = $0 }
            number("landingWindow", 0...0.3) { landingWindow = $0 }
            number("holdDelay", 0.1...1.5) { holdDelay = $0 }
            number("slop", 2...40) { slop = $0 }
            number("liftEcho", 0...0.4) { liftEcho = $0 }
            number("maxStep", 40...400) { maxStep = $0 }
            number("flingFitWindow", 0...0.1) { flingFitWindow = $0 }
            number("returnPointerDelay", 0.1...10) { returnPointerDelay = $0 }
            number("rotateDistance", 8...100) { rotateDistance = $0 }
            number("pinchDistance", 8...100) { pinchDistance = $0 }
            number("pinchKeyStep", 1.05...3) { pinchKeyStep = $0 }
            number("swipeDistance", 30...400) { swipeDistance = $0 }
            number("longPressRightClick", 0...3) { longPressRightClick = $0 == 0 ? 0 : max(0.4, $0) }
            bool("oneFingerScroll") { oneFingerScroll = $0 }
            bool("returnPointer") { returnPointer = $0 }
            bool("hideCursor") { hideCursor = $0 }
            bool("touchFeedback") { touchFeedback = $0 }
            bool("rotate") { rotate = $0 }
            if let m = json["pinch"] {
                guard let t = m as? String, let mode = PinchMode(rawValue: t.lowercased()) else {
                    throw ConfigError(description: "\(path): \"pinch\" must be \"magnify\", \"keys\" or \"none\"")
                }
                pinch = mode
            }
            if let m = json["momentumDeceleration"] as? NSNumber { momentumDeceleration = m.doubleValue }
            if !(0...0.9999).contains(momentumDeceleration) {
                throw ConfigError(description: "\(path): momentumDeceleration must be from 0 (off) to below 1, for example 0.996")
            }
            for (name, value) in json["gestures"] as? [String: Any] ?? [:] {
                guard GestureActions.gestureNames.contains(name) else {
                    throw ConfigError(description: "\(path): unknown gesture \"\(name)\". Known: " + GestureActions.gestureNames.joined(separator: ", "))
                }
                guard let text = value as? String else {
                    throw ConfigError(description: "\(path): the action for \"\(name)\" must be a string")
                }
                table[name] = text
            }
            // "apps": { "com.brave.Browser": { "three-swipe-left": "cmd+[" } }
            for (app, value) in json["apps"] as? [String: Any] ?? [:] {
                guard let gestures = value as? [String: Any] else {
                    throw ConfigError(description: "\(path): apps: \"\(app)\" must map gestures to actions")
                }
                for (name, value) in gestures {
                    guard GestureActions.gestureNames.contains(name) else {
                        throw ConfigError(description: "\(path): apps: \(app): unknown gesture \"\(name)\"")
                    }
                    guard let text = value as? String else {
                        throw ConfigError(description: "\(path): apps: \(app): the action for \"\(name)\" must be a string")
                    }
                    appTable[app.lowercased(), default: [:]][name] = text
                }
            }
        }
        for (app, gestures) in appTable {
            for (name, text) in gestures {
                do { appActions[app, default: [:]][name] = .some(try Action.parse(text)) } catch let e as ConfigError {
                    throw ConfigError(description: "\(path): apps: \(app): \(name): \(e.description)")
                }
            }
        }
        for (name, text) in table {
            do {
                if let a = try Action.parse(text) { actions[name] = a }
            } catch let e as ConfigError {
                throw ConfigError(description: "\(path): \(name): \(e.description)")
            }
        }
    }

    /// The action for a gesture in the frontmost app: its override if it has
    /// one, else the global action.
    func action(for name: String) -> Action? {
        if let app = NSWorkspace.shared.frontmostApplication {
            let keys = [app.bundleIdentifier, app.localizedName].compactMap { $0?.lowercased() }
            for key in keys {
                if let a = appActions[key]?[name] { return a }
            }
        }
        return actions[name]
    }

    func describe(_ name: String) -> String {
        action(for: name)?.description ?? "(nothing)"
    }

    /// The action every app gets unless it has an override.
    func describeGlobal(_ name: String) -> String {
        actions[name]?.description ?? "(nothing)"
    }

    /// The overrides, for `midas gestures`.
    var appOverrides: [(app: String, gesture: String, action: String)] {
        appActions.sorted { $0.key < $1.key }.flatMap { app, gestures in
            gestures.sorted { $0.key < $1.key }.map { (app, $0.key, $0.value?.description ?? "(nothing)") }
        }
    }

    func perform(_ name: String) {
        switch action(for: name) {
        case let .keys(combo)?:
            combo.post()
        case let .shell(command)?:
            do { try Shell.run(command) } catch { print("\(name): could not run \"\(command)\": \(error)") }
        case .appSwitcher?:
            // Only reachable without a held gesture; a single step is cmd+tab.
            AppSwitcher.shared.begin(forward: true)
            AppSwitcher.shared.end()
        case .callWindow?:
            if let d = touchDisplay { WindowMover.call(to: d) }
        case .keyboard?:
            OnScreenKeyboard.toggle(onto: touchDisplay)
        case nil:
            break
        }
    }

    /// The defaults as a config file, for `midas gestures --init`.
    static var defaultFile: String {
        let gestures = gestureNames.map { "    \"\($0)\": \"\(defaults[$0] ?? "none")\"" }.joined(separator: ",\n")
        return """
        {
          "edgeMargin": 0.025,
          "scrollScale": 1.0,
          "switcherStep": 100,
          "momentumDeceleration": 0.996,
          "minFlingSpeed": 300,
          "scrollSmoothing": 0.6,
          "landingWindow": 0.06,
          "oneFingerScroll": true,
          "pinch": "magnify",
          "returnPointer": true,
          "returnPointerDelay": 0.6,
          "hideCursor": true,
          "touchFeedback": true,
          "rotate": true,
          "longPressRightClick": 0.7,
          "gestures": {
        \(gestures)
          }
        }

        """
    }
}
