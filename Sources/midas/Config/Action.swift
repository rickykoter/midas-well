import CoreGraphics
import Foundation

/// What a gesture does: press a key combination, run a shell command, or open
/// the app switcher and keep it open while the fingers stay down.
enum Action: CustomStringConvertible {
    case keys(KeyCombo)
    case shell(String)
    case appSwitcher
    /// Move the focused window onto the touch display.
    case callWindow
    /// Show or hide the on-screen keyboard.
    case keyboard

    /// "cmd+tab", "option+space", "shell: open -a Safari", "app-switcher",
    /// "call-window", "keyboard" or "none".
    static func parse(_ text: String) throws -> Action? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t.lowercased() == "none" { return nil }
        if t.lowercased() == "app-switcher" { return .appSwitcher }
        if t.lowercased() == "call-window" { return .callWindow }
        if t.lowercased() == "keyboard" { return .keyboard }
        if t.lowercased().hasPrefix("shell:") {
            return .shell(String(t.dropFirst(6)).trimmingCharacters(in: .whitespaces))
        }
        return .keys(try KeyCombo(t))
    }

    var description: String {
        switch self {
        case let .keys(k): return k.text
        case let .shell(cmd): return "shell: \(cmd)"
        case .appSwitcher: return "app-switcher"
        case .callWindow: return "call-window"
        case .keyboard: return "keyboard"
        }
    }
}

/// A key and its modifiers, posted as the separate key presses a keyboard
/// would send, so the app switcher and system shortcuts see them.
struct KeyCombo {
    let text: String
    let key: CGKeyCode
    let modifiers: [(code: CGKeyCode, flag: CGEventFlags)]

    init(_ text: String) throws {
        let parts = text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.last, !last.isEmpty else { throw ConfigError(description: "empty key combination") }
        var mods: [(CGKeyCode, CGEventFlags)] = []
        for m in parts.dropLast() {
            guard let mod = KeyCombo.modifierTable[m] else {
                throw ConfigError(description: "unknown modifier \"\(m)\" in \"\(text)\"; use cmd, shift, option, ctrl or fn")
            }
            mods.append(mod)
        }
        guard let code = KeyCombo.keyTable[last] else {
            throw ConfigError(description: "unknown key \"\(last)\" in \"\(text)\"")
        }
        self.text = text
        self.key = code
        self.modifiers = mods
    }

    func post() {
        let source = CGEventSource(stateID: .hidSystemState)
        var flags: CGEventFlags = []
        func send(_ code: CGKeyCode, down: Bool) {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
            e.flags = flags
            e.post(tap: .cghidEventTap)
        }
        for m in modifiers {
            flags.insert(m.flag)
            send(m.code, down: true)
        }
        send(key, down: true)
        send(key, down: false)
        for m in modifiers.reversed() {
            flags.remove(m.flag)
            send(m.code, down: false)
        }
    }

    static let modifierTable: [String: (CGKeyCode, CGEventFlags)] = [
        "cmd": (55, .maskCommand), "command": (55, .maskCommand),
        "shift": (56, .maskShift),
        "option": (58, .maskAlternate), "opt": (58, .maskAlternate), "alt": (58, .maskAlternate),
        "ctrl": (59, .maskControl), "control": (59, .maskControl),
        "fn": (63, .maskSecondaryFn),
    ]

    // Virtual key codes of the ANSI layout (Carbon's kVK_* values).
    static let keyTable: [String: CGKeyCode] = {
        var t: [String: CGKeyCode] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
            "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
            "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
            "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
            "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
            "n": 45, "m": 46, ".": 47, "`": 50,
            "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51,
            "escape": 53, "esc": 53, "forwarddelete": 117,
            "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            "left": 123, "right": 124, "down": 125, "up": 126,
        ]
        let fkeys: [CGKeyCode] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        for (i, code) in fkeys.enumerated() { t["f\(i + 1)"] = code }
        return t
    }()
}
