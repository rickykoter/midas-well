import AppKit
import CoreGraphics
import Foundation
import IOKit
import IOKit.hid

// HID usages this tool reads. Page 0x0D is Digitizers, page 0x01 is Generic Desktop.
private let pageDigitizer: UInt32 = 0x0D
private let pageDesktop: UInt32 = 0x01
private let usageTouchScreen: UInt32 = 0x04
private let usageFinger: UInt32 = 0x22
private let usageTipSwitch: UInt32 = 0x42
private let usageConfidence: UInt32 = 0x47
private let usageContactID: UInt32 = 0x51
private let usageX: UInt32 = 0x30
private let usageY: UInt32 = 0x31

// MARK: - HID helpers

func hidInt(_ device: IOHIDDevice, _ key: String) -> Int {
    (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue ?? 0
}

func hidString(_ device: IOHIDDevice, _ key: String) -> String {
    (IOHIDDeviceGetProperty(device, key as CFString) as? String) ?? ""
}

/// True if the device declares a Touch Screen collection (page 0x0D, usage 0x04).
func isTouchScreen(_ device: IOHIDDevice) -> Bool {
    let pairs = IOHIDDeviceGetProperty(device, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Any]] ?? []
    return pairs.contains {
        ($0[kIOHIDDeviceUsagePageKey] as? NSNumber)?.uint32Value == pageDigitizer &&
        ($0[kIOHIDDeviceUsageKey] as? NSNumber)?.uint32Value == usageTouchScreen
    }
}

func describe(_ device: IOHIDDevice) -> String {
    String(format: "%04x:%04x  page 0x%04x usage 0x%02x  %@  %@",
           hidInt(device, kIOHIDVendorIDKey), hidInt(device, kIOHIDProductIDKey),
           hidInt(device, kIOHIDPrimaryUsagePageKey), hidInt(device, kIOHIDPrimaryUsageKey),
           hidString(device, kIOHIDTransportKey).padding(toLength: 6, withPad: " ", startingAt: 0),
           hidString(device, kIOHIDProductKey))
}

// MARK: - Touch reader

/// Reads a touch screen through IOHIDManager and reports the fingers that are
/// down after each input report.
final class TouchReader {
    private enum Field { case tip, confidence, contactID, x, y }

    private struct ElementInfo {
        let field: Field
        let slot: UInt32  // cookie of the finger collection the element sits in
        let fromMouse: Bool
        let min: Int
        let max: Int
    }

    private struct Slot {
        var tip = false
        var confident = true
        var contactID: Int?
        var nx: CGFloat = 0
        var ny: CGFloat = 0
        var dirty = false
        /// The contact ID this slot last put in `active`, so a lift or an ID
        /// change removes that contact and leaves no ghost finger.
        var activeID: Int?
    }

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    /// Cookies are numbered per interface, so the key includes the device.
    private struct ElementKey: Hashable {
        let device: ObjectIdentifier
        let cookie: IOHIDElementCookie
    }
    private var elements: [ElementKey: ElementInfo] = [:]
    private var slots: [UInt32: Slot] = [:]
    private var active: [Int: (nx: CGFloat, ny: CGFloat)] = [:]
    private var pendingStamp: UInt64?
    private var flushScheduled = false

    /// Called on the main run loop with the normalised contacts that are down.
    var onFrame: (([(id: Int, nx: CGFloat, ny: CGFloat)]) -> Void)?
    var onDevice: ((IOHIDDevice, Bool) -> Void)?
    var verbose = false
    /// Device Mode to write when the touch screen attaches; nil leaves it alone.
    var inputMode: Int? = DeviceMode.multiTouch
    /// Mode each touch screen had before it was changed, for `restoreModes`.
    private var savedModes: [(IOHIDDevice, Int)] = []
    /// Matching by touch-screen usage (no vid:pid known at start-up).
    private var matchingByUsage = false
    private var matchedIDs: Set<[Int]> = []

    func restoreModes() {
        for (d, m) in savedModes { DeviceMode.set(d, mode: m) }
        savedModes.removeAll()
    }

    /// Returns the IOKit status of opening the manager.
    func start(vendorID: Int?, productID: Int?, seize: Bool) -> IOReturn {
        var match: [String: Any] = [:]
        if let v = vendorID, let p = productID {
            match[kIOHIDVendorIDKey] = v
            match[kIOHIDProductIDKey] = p
        } else {
            match[kIOHIDDeviceUsagePageKey] = Int(pageDigitizer)
            match[kIOHIDDeviceUsageKey] = Int(usageTouchScreen)
            matchingByUsage = true
        }
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            Unmanaged<TouchReader>.fromOpaque(ctx!).takeUnretainedValue().attached(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, device in
            Unmanaged<TouchReader>.fromOpaque(ctx!).takeUnretainedValue().detached(device)
        }, ctx)
        IOHIDManagerRegisterInputValueCallback(manager, { ctx, _, _, value in
            Unmanaged<TouchReader>.fromOpaque(ctx!).takeUnretainedValue().received(value)
        }, ctx)
        // Common modes, so touches still arrive while a menu (the menu bar
        // item's, or a context menu) runs the loop in its tracking mode.
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        // Seizing stops macOS from also treating the panel as a mouse on the main display.
        let options = seize ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone
        return IOHIDManagerOpen(manager, IOOptionBits(options))
    }

    func openShared() -> IOReturn {
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func attached(_ device: IOHIDDevice) {
        guard isTouchScreen(device) else {
            attachMouse(device)
            return
        }
        let v = hidInt(device, kIOHIDVendorIDKey), p = hidInt(device, kIOHIDProductIDKey)
        if matchingByUsage, v != 0, !matchedIDs.contains([v, p]) {
            // Started before the panel was plugged in, so only its touch
            // interface matched. Match its other interfaces too, so the
            // absolute mouse is seized as well and macOS does not move the
            // cursor with it.
            matchedIDs.insert([v, p])
            var list: [[String: Any]] = [[kIOHIDDeviceUsagePageKey: Int(pageDigitizer), kIOHIDDeviceUsageKey: Int(usageTouchScreen)]]
            for ids in matchedIDs { list.append([kIOHIDVendorIDKey: ids[0], kIOHIDProductIDKey: ids[1]]) }
            DispatchQueue.main.async { [manager] in
                IOHIDManagerSetDeviceMatchingMultiple(manager, list as CFArray)
            }
        }
        touchInterface = ObjectIdentifier(device)
        if let mode = inputMode {
            touchDevice = device
            if let (old, status) = switchMode(device, mode) {
                print(String(format: "Device Mode: wrote %d (0x%08x)", mode, status))
                // The panel's reply to a read cannot be trusted, so assume it
                // started in mouse mode (0) unless the read looked valid.
                if status == kIOReturnSuccess, (old ?? 0) != mode { savedModes.append((device, old ?? 0)) }
            } else {
                print("Device Mode: the panel declares no Device Mode feature")
            }
        }
        let all = IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] ?? []
        for e in all where IOHIDElementGetType(e) != kIOHIDElementTypeCollection {
            let page = IOHIDElementGetUsagePage(e), usage = IOHIDElementGetUsage(e)
            let field: Field
            switch (page, usage) {
            case (pageDigitizer, usageTipSwitch): field = .tip
            case (pageDigitizer, usageConfidence): field = .confidence
            case (pageDigitizer, usageContactID): field = .contactID
            case (pageDesktop, usageX): field = .x
            case (pageDesktop, usageY): field = .y
            default: continue
            }
            elements[ElementKey(device: ObjectIdentifier(device), cookie: IOHIDElementGetCookie(e))] = ElementInfo(
                field: field, slot: fingerCollection(of: e), fromMouse: false,
                min: IOHIDElementGetLogicalMin(e), max: IOHIDElementGetLogicalMax(e))
        }
        if verbose {
            let n = Set(elements.values.map(\.slot)).count
            print("touch elements: \(elements.count) in \(n) contact slot(s)")
        }
        onDevice?(device, true)
    }

    /// Slot used for the single contact read from an absolute-mouse interface.
    private let mouseSlot: UInt32 = 0xFFFF_0000
    /// Set once the panel sends real touch reports; mouse reports are then ignored.
    private var sawTouchReports = false
    /// The touch interface, kept to switch it back to multi-touch if it resets.
    private var touchDevice: IOHIDDevice?
    /// The touch interface that is attached, with or without a mode switch.
    private var touchInterface: ObjectIdentifier?
    /// True while a touch controller is attached.
    var connected: Bool { touchInterface != nil }
    private var lastModeRetry: TimeInterval = 0

    /// Reads Contact Count Maximum (feature 2), then writes the Device Mode.
    /// The MSI MP161E6T's controller ignores the mode write unless the read comes first,
    /// which is the order Windows uses.
    private func switchMode(_ device: IOHIDDevice, _ mode: Int) -> (old: Int?, status: IOReturn)? {
        _ = DeviceMode.get(device, 2)
        return DeviceMode.set(device, mode: mode)
    }

    /// Many panels start in a mode where touches arrive only on their absolute
    /// mouse interface. Read it as one finger: button 1 is the touch, X and Y
    /// the position. Relative mice are skipped.
    private func attachMouse(_ device: IOHIDDevice) {
        // Some firmware takes the mode switch only on this interface.
        if let mode = inputMode, let (old, status) = DeviceMode.set(device, mode: mode) {
            if verbose { print(String(format: "Device Mode (mouse interface): wrote %d (0x%08x)", mode, status)) }
            if status == kIOReturnSuccess, (old ?? 0) != mode { savedModes.append((device, old ?? 0)) }
        }
        let all = IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] ?? []
        var found: [(IOHIDElement, Field)] = []
        for e in all where IOHIDElementGetType(e) == kIOHIDElementTypeInput_Misc || IOHIDElementGetType(e) == kIOHIDElementTypeInput_Button {
            switch (IOHIDElementGetUsagePage(e), IOHIDElementGetUsage(e)) {
            case (0x09, 0x01): found.append((e, .tip))
            case (pageDesktop, usageX) where !IOHIDElementIsRelative(e): found.append((e, .x))
            case (pageDesktop, usageY) where !IOHIDElementIsRelative(e): found.append((e, .y))
            default: break
            }
        }
        if Set(found.map { "\($0.1)" }).count == 3 {
            for (e, field) in found {
                elements[ElementKey(device: ObjectIdentifier(device), cookie: IOHIDElementGetCookie(e))] = ElementInfo(
                    field: field, slot: mouseSlot, fromMouse: true,
                    min: IOHIDElementGetLogicalMin(e), max: IOHIDElementGetLogicalMax(e))
            }
            if verbose { print("absolute mouse interface: read as one finger until touch reports arrive") }
        }
        onDevice?(device, true)
    }

    private func detached(_ device: IOHIDDevice) {
        let id = ObjectIdentifier(device)
        elements = elements.filter { $0.key.device != id }
        // It comes back in its own mode, so there is nothing to restore.
        savedModes.removeAll { ObjectIdentifier($0.0) == id }
        if touchInterface == id {
            touchInterface = nil
            touchDevice = nil
            sawTouchReports = false
        }
        slots.removeAll()
        active.removeAll()
        onFrame?([])  // lift everything so no button stays pressed
        onDevice?(device, false)
    }

    /// Cookie of the nearest enclosing Finger collection, or of the direct
    /// parent for single-touch panels that do not declare one.
    private func fingerCollection(of element: IOHIDElement) -> UInt32 {
        var e = IOHIDElementGetParent(element)
        let fallback = e.map { IOHIDElementGetCookie($0) } ?? 0
        while let c = e {
            if IOHIDElementGetUsagePage(c) == pageDigitizer, IOHIDElementGetUsage(c) == usageFinger {
                return IOHIDElementGetCookie(c)
            }
            e = IOHIDElementGetParent(c)
        }
        return fallback
    }

    private func received(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let key = ElementKey(device: ObjectIdentifier(IOHIDElementGetDevice(element)), cookie: IOHIDElementGetCookie(element))
        guard let info = elements[key] else { return }
        if info.fromMouse && sawTouchReports {
            // Mouse reports again after touch reports: the controller has reset
            // to mouse mode (monitor sleep, for example). Switch it back; this
            // touch is lost.
            let now = ProcessInfo.processInfo.systemUptime
            if let d = touchDevice, let mode = inputMode, now - lastModeRetry > 2 {
                lastModeRetry = now
                let r = switchMode(d, mode)
                print(String(format: "Panel fell back to mouse mode; switched it to %d again (0x%08x)", mode, r?.status ?? 0))
            }
            return
        }
        if !info.fromMouse && !sawTouchReports {
            sawTouchReports = true
            if verbose { print("touch reports arriving; ignoring the mouse interface from now on") }
            if slots[mouseSlot] != nil {
                slots[mouseSlot]?.tip = false
                slots[mouseSlot]?.dirty = true
            }
        }

        // Every value from one input report carries the same timestamp, so a
        // new timestamp means the previous report is complete.
        let stamp = IOHIDValueGetTimeStamp(value)
        if let p = pendingStamp, p != stamp { flush() }
        pendingStamp = stamp

        let raw = IOHIDValueGetIntegerValue(value)
        var slot = slots[info.slot] ?? Slot()
        switch info.field {
        case .tip: slot.tip = raw != 0
        case .confidence: slot.confident = raw != 0
        case .contactID: slot.contactID = raw
        case .x: slot.nx = normalise(raw, info)
        case .y: slot.ny = normalise(raw, info)
        }
        slot.dirty = true
        slots[info.slot] = slot

        if !flushScheduled {
            flushScheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.flushScheduled = false
                self?.flush()
            }
        }
    }

    private func normalise(_ raw: Int, _ info: ElementInfo) -> CGFloat {
        guard info.max > info.min else { return 0 }
        return Swift.min(1, Swift.max(0, CGFloat(raw - info.min) / CGFloat(info.max - info.min)))
    }

    private func flush() {
        guard pendingStamp != nil else { return }
        pendingStamp = nil

        // Removals first, so a contact that moved to another slot in this
        // report is not removed by the slot it left.
        func liveID(_ key: UInt32, _ slot: Slot) -> Int? {
            slot.tip && slot.confident ? (slot.contactID ?? Int(key)) : nil
        }
        for (key, slot) in slots where slot.dirty {
            if let old = slot.activeID, old != liveID(key, slot) { active[old] = nil }
        }
        for (key, slot) in slots {
            let id = liveID(key, slot)
            if let id { active[id] = (slot.nx, slot.ny) }
            slots[key]?.activeID = id
            slots[key]?.dirty = false
        }

        let frame = active.sorted { $0.key < $1.key }.map { (id: $0.key, nx: $0.value.nx, ny: $0.value.ny) }
        if verbose {
            print("frame: " + frame.map { "#\($0.id) " + String(format: "%.3f,%.3f", $0.nx, $0.ny) }.joined(separator: "  "))
        }
        onFrame?(frame)
    }
}
