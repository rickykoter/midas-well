import AppKit
import Foundation

/// The menu bar item: pause touch, switch features on and off, and open the
/// config. Switches are written to the config file, which `run` watches and
/// reloads, so a menu change and a hand edit work the same way.
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let icon = MidasIcon()
    private let menu = NSMenu()
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "Pause Touch", action: #selector(togglePause), keyEquivalent: "")
    private let keyboardItem = NSMenuItem(title: "On-Screen Keyboard", action: #selector(toggleKeyboard), keyEquivalent: "")
    /// The display the keyboard is moved onto.
    var touchDisplay: CGDirectDisplayID?
    private var toggles: [(item: NSMenuItem, isOn: (GestureActions) -> Bool, key: String, on: Any, off: Any)] = []
    private let configPath: String

    private(set) var paused = false
    var onPause: ((Bool) -> Void)?
    var onReload: (() -> Void)?
    var onQuit: (() -> Void)?
    private var actions: GestureActions {
        didSet {
            // What switching a feature back on restores.
            if actions.pinch != .none { pinchOn = actions.pinch.rawValue }
            if actions.longPressRightClick > 0 { longPressOn = actions.longPressRightClick }
        }
    }
    private var pinchOn = PinchMode.magnify.rawValue
    private var longPressOn = 0.7
    /// What the driver is doing, while nothing is wrong and touch is not paused.
    private var status = "Starting"
    private var missingPermission: Permission?
    private let permissionItem = NSMenuItem(title: "Open Privacy Settings", action: #selector(openPermission), keyEquivalent: "")
    private var configError: String?

    init(configPath: String, actions: GestureActions) {
        self.configPath = configPath
        self.actions = actions
        super.init()
        if actions.pinch != .none { pinchOn = actions.pinch.rawValue }
        if actions.longPressRightClick > 0 { longPressOn = actions.longPressRightClick }
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        permissionItem.target = self
        menu.addItem(permissionItem)
        pauseItem.target = self
        menu.addItem(pauseItem)
        keyboardItem.target = self
        menu.addItem(keyboardItem)
        menu.delegate = self
        menu.addItem(.separator())
        addToggle("One-Finger Scroll", "oneFingerScroll", true, false) { $0.oneFingerScroll }
        addToggle("Pinch to Zoom", "pinch", "magnify", "none") { $0.pinch != .none }
        addToggle("Rotate", "rotate", true, false) { $0.rotate }
        addToggle("Long Press for Right Click", "longPressRightClick", 0.7, 0) { $0.longPressRightClick > 0 }
        addToggle("Hide Pointer While Touching", "hideCursor", true, false) { $0.hideCursor }
        addToggle("Return Pointer After Touch", "returnPointer", true, false) { $0.returnPointer }
        addToggle("Touch Feedback", "touchFeedback", true, false) { $0.touchFeedback }
        menu.addItem(.separator())
        menu.addItem(action("Open Config File", #selector(openConfig)))
        menu.addItem(action("Reload Config", #selector(reload)))
        menu.addItem(.separator())
        menu.addItem(action("Quit Midas Well", #selector(quit)))
        item.menu = menu
        refresh()
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        i.target = self
        return i
    }

    private func addToggle(_ title: String, _ key: String, _ on: Any, _ off: Any, _ isOn: @escaping (GestureActions) -> Bool) {
        let i = action(title, #selector(toggle(_:)))
        i.tag = toggles.count
        toggles.append((i, isOn, key, on, off))
        menu.addItem(i)
    }

    func update(actions: GestureActions) {
        self.actions = actions
        configError = nil
        refresh()
    }

    func update(configError: String) {
        self.configError = configError
        refresh()
    }

    func update(status: String, missingPermission: Permission?) {
        guard status != self.status || missingPermission != self.missingPermission else { return }
        self.status = status
        self.missingPermission = missingPermission
        refresh()
    }

    private func refresh() {
        if let button = item.button {
            if missingPermission != nil {
                icon.show(symbol: "exclamationmark.triangle", on: button)
            } else if paused {
                icon.show(symbol: "hand.raised.slash", on: button)
            } else {
                icon.show(on: button)
            }
        }
        permissionItem.isHidden = missingPermission == nil
        if let missingPermission {
            statusLine.title = "Needs the \(missingPermission.rawValue) permission"
        } else if let configError {
            statusLine.title = "Config error: " + configError
        } else if paused {
            statusLine.title = "Touch paused"
        } else {
            statusLine.title = status
        }
        pauseItem.state = paused ? .on : .off
        for t in toggles { t.item.state = t.isOn(actions) ? .on : .off }
    }

    func menuWillOpen(_ menu: NSMenu) {
        keyboardItem.state = OnScreenKeyboard.isShown ? .on : .off
    }

    @objc private func toggleKeyboard() {
        OnScreenKeyboard.toggle(onto: touchDisplay)
    }

    @objc private func togglePause() {
        paused.toggle()
        onPause?(paused)
        refresh()
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        let t = toggles[sender.tag]
        // Back on as it was set before: pinch by keys, a long press delay.
        let on: Any = t.key == "pinch" ? pinchOn : t.key == "longPressRightClick" ? longPressOn : t.on
        do {
            try ConfigFile.set(t.key, to: t.isOn(actions) ? t.off : on, at: configPath)
        } catch {
            update(configError: "\(error)")
            return
        }
        onReload?()
    }

    @objc private func openConfig() {
        do { try ConfigFile.ensureExists(at: configPath) } catch {
            update(configError: "\(error)")
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: configPath))
    }

    @objc private func openPermission() {
        if let p = missingPermission { NSWorkspace.shared.open(p.settings) }
    }

    @objc private func reload() { onReload?() }
    @objc private func quit() { onQuit?() }
}
