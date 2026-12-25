import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import IOKit
import IOKit.hid

func connectedTouchScreen() -> IOHIDDevice? {
    let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(m, [kIOHIDDeviceUsagePageKey: 0x0D, kIOHIDDeviceUsageKey: 0x04] as CFDictionary)
    return (IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice>)?.first
}

struct RunOptions {
    var dryRun = false
    var verbose = false
    var seize = true
    var keepMode = false
    var showMenu = true
    /// Run by the login item: a missing display or permission is something to
    /// wait for, not an error to stop on.
    var wait = false
    var configPath = ConfigFile.defaultPath
    /// Overrides the config's "display".
    var display: String?
    var recordPath: String?
    var rotation: Int?
    var device: (vendor: Int, product: Int)?

    /// Takes the options out of `args`; anything left over is an error.
    static func parse() -> RunOptions {
        var o = RunOptions()
        o.dryRun = flag("--dry-run")
        o.verbose = flag("--verbose")
        o.seize = !flag("--no-seize")
        o.keepMode = flag("--keep-mode")
        o.showMenu = !flag("--no-menu")
        o.wait = flag("--wait")
        o.configPath = option("--config") ?? o.configPath
        o.display = option("--display")
        o.recordPath = option("--record")
        o.rotation = option("--rotate").map { v -> Int in
            guard let r = Int(v), [0, 90, 180, 270].contains(r) else { fail("--rotate takes 0, 90, 180 or 270") }
            return r
        }
        if let d = option("--device") {
            let parts = d.split(separator: ":").compactMap { Int($0, radix: 16) }
            guard parts.count == 2 else { fail("--device takes hex vid:pid, for example 0eef:c002") }
            o.device = (parts[0], parts[1])
        }
        if !args.isEmpty { fail("unknown argument: \(args[0])\n\n\(usage)") }
        return o
    }
}

func run() -> Never {
    setvbuf(stdout, nil, _IOLBF, 0)
    let driver = Driver(RunOptions.parse())
    driver.start()
    // An app run loop, so the feedback window draws; no Dock icon. The
    // activity keeps App Nap from slowing the hold and momentum timers.
    let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "reading the touch screen")
    defer { ProcessInfo.processInfo.endActivity(activity) }
    // Nothing refers to the driver from here on; keep it alive all the same.
    withExtendedLifetime(driver) { NSApplication.shared.run() }
    exit(0)
}

/// Connects the touch reader to the gesture engine and the engine to the
/// screen, and keeps that going across replugs, config changes and pauses.
final class Driver {
    private let options: RunOptions
    private var actions: GestureActions
    private let reader = TouchReader()
    private let engine: GestureEngine
    /// Posts events; nil in a dry run, which only prints them.
    private let events: CGEventSink?
    private let log: LogSink?
    private let pointerReturn = PointerReturn()
    private let feedback = TouchFeedback()
    private var recorder: FrameRecorder?
    private var menu: StatusMenu?

    private var picker: DisplayPicker
    /// The touch screen's display; nil while it is unplugged. Touches are
    /// dropped then, never sent to another display.
    private var display: DisplayInfo?
    private var missingPermission: Permission?
    private var paused = false
    private var tickScheduled = false
    private var configStamp: Date?
    private var configError: String?
    private var signalSources: [DispatchSourceSignal] = []

    init(_ options: RunOptions) {
        self.options = options
        do { actions = try GestureActions(path: options.configPath) } catch {
            guard options.wait else { fail("\(error)") }
            // The login item goes on with the defaults, as after a bad edit.
            print("Config not used: \(error)")
            configError = "\(error)"
            actions = GestureActions.standard
        }
        picker = DisplayPicker(query: options.display ?? actions.display)
        if options.dryRun {
            let log = LogSink()
            self.log = log
            events = nil
            engine = GestureEngine(sink: log)
        } else {
            let events = CGEventSink(actions: actions)
            self.events = events
            log = nil
            engine = GestureEngine(sink: events)
        }
    }

    // MARK: Start

    func start() {
        NSApplication.shared.setActivationPolicy(.accessory)
        // Many panels also expose an absolute-mouse interface that macOS drives
        // on its own. Matching by vid:pid takes every interface of the panel, so
        // that seizing it stops the system pointer from acting on each touch too.
        var device = options.device
        let connected = connectedTouchScreen()
        if device == nil, let d = connected {
            device = (hidInt(d, kIOHIDVendorIDKey), hidInt(d, kIOHIDProductIDKey))
            print(String(format: "Touch screen: %04x:%04x %@", device!.vendor, device!.product, hidString(d, kIOHIDProductKey)))
        }
        findDisplay(touchConnected: connected != nil)
        if display == nil {
            let why = picker.explanation(allDisplays(), touchConnected: connected != nil)
            guard options.wait else { fail(why) }
            print("Waiting for the display. " + why)
        }
        if !options.dryRun { checkAccessibility() }
        print("Gestures: " + (actions.fileExists ? options.configPath : "defaults (no \(options.configPath))"))

        connectParts()
        configure(actions)
        if let path = options.recordPath {
            guard let display else { fail("--record needs the display to be connected") }
            do { recorder = try FrameRecorder(path: path, bounds: CGDisplayBounds(display.id)) } catch { fail("\(error)") }
            print("Recording frames to \(path)")
        }
        if options.showMenu { addMenu() }
        stopOnSignals()
        openReader(device)
        refresh()
        watch()
        print("Ready. Ctrl-C to stop.")
    }

    private func checkAccessibility() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(prompt) { return }
        let message = "Posting pointer events needs the Accessibility permission.\nAllow this terminal (or the midas binary) in System Settings > Privacy & Security > Accessibility"
        guard options.wait else { fail(message + ", then run again.") }
        missingPermission = .accessibility
        print(message + ". Touches are ignored until then.")
    }

    private func openReader(_ device: (vendor: Int, product: Int)?) {
        var status = reader.start(vendorID: device?.vendor, productID: device?.product, seize: options.seize)
        if status != kIOReturnSuccess && status != kIOReturnNotPermitted && options.seize {
            print(String(format: "Exclusive open failed (0x%08x); trying shared access.", status))
            status = reader.openShared()
        }
        if status == kIOReturnNotPermitted {
            IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            let message = "Reading the touch screen needs the Input Monitoring permission.\nAllow this terminal (or the midas binary) in System Settings > Privacy & Security > Input Monitoring"
            guard options.wait else { fail(message + ", then run again.") }
            print(message + ".")
            missingPermission = .inputMonitoring
            // Only a new process gets the permission, so start over now and then.
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.stop(status: exitRetryLater) }
        } else if status != kIOReturnSuccess {
            fail(String(format: "IOHIDManagerOpen failed: 0x%08x", status))
        }
    }

    private func connectParts() {
        reader.verbose = options.verbose
        if options.keepMode { reader.inputMode = nil }
        reader.onFrame = { [unowned self] in frame($0) }
        reader.onDevice = { [unowned self] device, attached in
            print((attached ? "Touch controller attached: " : "Touch controller removed: ") + describe(device))
            refresh()
        }
        if let events {
            pointerReturn.busy = { events.coasting || AppSwitcher.shared.active }
            events.onPress = { [unowned self] in feedback.click(at: $0) }
        }
        log?.describeAction = { [unowned self] in actions.describe($0) }
        log?.isSwitcher = { [unowned self] in
            if case .appSwitcher? = actions.action(for: $0) { return true } else { return false }
        }
    }

    // MARK: Touches

    private func frame(_ frame: [(id: Int, nx: CGFloat, ny: CGFloat)]) {
        if paused || missingPermission != nil { return }
        // The display can go a moment before the panel does.
        guard let id = display?.id, CGDisplayIsActive(id) != 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let mapper = DisplayMapper(display: id, rotationOverride: options.rotation)
        let contacts = frame.map { Contact(id: $0.id, point: mapper.point(nx: $0.nx, ny: $0.ny)) }
        engine.bounds = CGDisplayBounds(id)
        recorder?.record(t: now, contacts: contacts)
        if !options.dryRun {
            pointerReturn.frame(fingers: contacts.count)
            feedback.frame(contacts)
        }
        engine.update(contacts, now: now)
        // A finger resting still sends no further reports, so the press for
        // press-and-hold has to come from a timer.
        scheduleTick()
    }

    /// Ticks until the engine no longer waits on one, so a timer left over
    /// from an earlier touch cannot fire early and leave a new touch unticked.
    private func scheduleTick() {
        guard engine.needsTick && !tickScheduled else { return }
        tickScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [self] in
            tickScheduled = false
            engine.tick(now: ProcessInfo.processInfo.systemUptime)
            scheduleTick()
        }
    }

    /// Drops whatever the fingers were doing, without a click or fling.
    private func dropTouch() {
        engine.cancel()
        events?.cancelMomentum()
        pointerReturn.frame(fingers: 0)
        feedback.frame([])
    }

    // MARK: Displays

    /// Looks the display up afresh. After a replug it is often back under a
    /// new ID, before or after the touch controller.
    private func findDisplay(touchConnected: Bool) {
        let found = picker.pick(from: allDisplays(), touchConnected: touchConnected)
        guard found != display else { return }
        if display != nil { dropTouch() }
        display = found
        pointerReturn.display = found?.id
        feedback.display = found?.id
        actions.touchDisplay = found?.id
        menu?.touchDisplay = found?.id
        if let found {
            print("Display: \(found.name) (\(found.id)) at \(CGDisplayBounds(found.id))")
        } else {
            print("Display unplugged; touches are ignored until it is back.")
        }
    }

    /// Brings the display, the permission and the menu up to date.
    private func refresh() {
        findDisplay(touchConnected: reader.connected)
        // It can be granted, or taken away, while this runs.
        if !options.dryRun && missingPermission != .inputMonitoring {
            let allowed = AXIsProcessTrusted()
            if allowed != (missingPermission == nil) {
                print(allowed ? "Accessibility allowed." : "Accessibility not allowed any more; touches are ignored.")
                if !allowed { dropTouch() }
                missingPermission = allowed ? nil : .accessibility
            }
        }
        let status = display == nil ? "Waiting for the display"
            : reader.connected ? "Touch on \(display!.name)" : "Waiting for the touch screen"
        menu?.update(status: status, missingPermission: missingPermission)
    }

    private func watch() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [unowned self] _ in
            refresh()
        }
        // The config file, a permission being granted, and any display change
        // that came without a notification.
        let timer = Timer(timeInterval: 1, repeats: true) { [unowned self] _ in
            if ConfigFile.modified(options.configPath) != configStamp { reload() }
            refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: Config and menu

    /// Everything the config sets, applied at start and on every reload.
    private func configure(_ a: GestureActions) {
        actions = a
        a.touchDisplay = display?.id
        events?.actions = a
        events?.deceleration = a.momentumDeceleration
        events?.minFlingSpeed = a.minFlingSpeed
        log?.minFlingSpeed = a.minFlingSpeed
        engine.edgeMargin = a.edgeMargin
        engine.scrollScale = a.scrollScale
        engine.switcherStep = a.switcherStep
        EngineSettings(actions: a).apply(to: engine)
        pointerReturn.returnHome = a.returnPointer
        pointerReturn.hideCursor = a.hideCursor
        pointerReturn.delay = a.returnPointerDelay
        feedback.enabled = a.touchFeedback
        configStamp = ConfigFile.modified(options.configPath)
    }

    /// A broken file keeps the settings that were running.
    private func reload() {
        configStamp = ConfigFile.modified(options.configPath)
        do {
            let a = try GestureActions(path: options.configPath)
            let query = options.display ?? a.display
            if query != picker.query { picker = DisplayPicker(query: query) }
            configure(a)
            menu?.update(actions: a)
            print("Config reloaded.")
        } catch {
            print("Config not reloaded: \(error)")
            menu?.update(configError: "\(error)")
        }
        refresh()
    }

    private func addMenu() {
        let m = StatusMenu(configPath: options.configPath, actions: actions)
        m.touchDisplay = display?.id
        m.onReload = { [unowned self] in reload() }
        m.onPause = { [unowned self] p in
            paused = p
            if p { dropTouch() }
            print(p ? "Touch paused." : "Touch resumed.")
        }
        m.onQuit = { [unowned self] in stop(status: 0) }
        if let configError { m.update(configError: configError) }
        menu = m
    }

    // MARK: Stop

    /// Lets go of everything and puts the panel back in its own mode, so macOS
    /// can use it as a mouse again without a replug.
    private func stop(status: Int32) -> Never {
        AppSwitcher.shared.end()  // never leave Cmd held down
        Cursor.show()
        reader.restoreModes()
        exit(status)
    }

    private func stopOnSignals() {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [unowned self] in stop(status: 0) }
            source.resume()
            signalSources.append(source)
        }
    }
}
