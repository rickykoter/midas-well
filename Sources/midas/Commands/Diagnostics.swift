import AppKit
import CoreGraphics
import Foundation
import IOKit
import IOKit.hid

// MARK: - probe

func probe(watch: Bool) -> Never {
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(manager, nil)

    if !watch {
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        let external = devices.filter { !(IOHIDDeviceGetProperty($0, kIOHIDBuiltInKey as CFString) as? Bool ?? false) }
        for d in external.sorted(by: { describe($0) < describe($1) }) {
            print((isTouchScreen(d) ? "TOUCH  " : "       ") + describe(d))
        }
        let found = external.contains(where: isTouchScreen)
        print(found ? "\nA touch controller is present. Try: midas run --dry-run --verbose"
                    : "\nNo external touch controller (usage page 0x0D) is enumerated.")
        exit(found ? 0 : 1)
    }

    IOHIDManagerRegisterDeviceMatchingCallback(manager, { _, _, _, d in
        print((isTouchScreen(d) ? "+ TOUCH  " : "+        ") + describe(d))
    }, nil)
    IOHIDManagerRegisterDeviceRemovalCallback(manager, { _, _, _, d in
        print("-        " + describe(d))
    }, nil)
    IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    print("Watching HID devices. Replug the monitor now. Ctrl-C to stop.")
    setvbuf(stdout, nil, _IOLBF, 0)
    CFRunLoopRun()
    exit(0)
}

// MARK: - dump

func dump() -> Never {
    let mode = option("--mode").map { v -> Int in
        guard let m = Int(v), (0...255).contains(m) else { fail("--mode takes a number, for example 2") }
        return m
    }
    guard let touch = connectedTouchScreen() else { fail("No touch screen is connected. Run: midas probe") }
    let vid = hidInt(touch, kIOHIDVendorIDKey), pid = hidInt(touch, kIOHIDProductIDKey)
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: vid, kIOHIDProductIDKey: pid] as CFDictionary)
    let status = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    if status != kIOReturnSuccess {
        fail(String(format: "IOHIDManagerOpen failed: 0x%08x. Input Monitoring must be allowed for this terminal.", status))
    }
    setvbuf(stdout, nil, _IOLBF, 0)
    let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
    for d in devices {
        let page = hidInt(d, kIOHIDPrimaryUsagePageKey), usage = hidInt(d, kIOHIDPrimaryUsageKey)
        let tag = String(format: "[%02x:%02x]", page, usage)
        print("\(tag) " + describe(d))
        if isTouchScreen(d), let id = DeviceMode.reportID(d) {
            let before = DeviceMode.get(d, id)
            print("\(tag) Device Mode feature report \(id): " + (before.map { $0.map { String(format: "%02x", $0) }.joined(separator: " ") } ?? "read failed"))
            if let mode, let (_, r) = DeviceMode.set(d, mode: mode) {
                print(String(format: "\(tag) wrote %02x %02x 00: 0x%08x", id, mode, r))
            }
        }
        let size = max(hidInt(d, kIOHIDMaxInputReportSizeKey), 64)
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        let ctx = Unmanaged.passRetained(tag as NSString).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(d, buffer, size, { ctx, _, _, _, id, report, len in
            let tag = Unmanaged<NSString>.fromOpaque(ctx!).takeUnretainedValue()
            print("\(tag) id \(id): " + hex(UnsafeBufferPointer(start: report, count: len)))
        }, ctx)
    }
    IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    print("Touch the screen. Ctrl-C to stop.")
    CFRunLoopRun()
    exit(0)
}

// MARK: - modeprobe

func modeprobe() -> Never {
    guard let touch = connectedTouchScreen() else { fail("No touch screen is connected. Run: midas probe") }
    let vid = hidInt(touch, kIOHIDVendorIDKey), pid = hidInt(touch, kIOHIDProductIDKey)
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: vid, kIOHIDProductIDKey: pid] as CFDictionary)
    let status = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    if status != kIOReturnSuccess {
        fail(String(format: "IOHIDManagerOpen failed: 0x%08x. Stop any running midas, and allow Input Monitoring for this terminal.", status))
    }
    setvbuf(stdout, nil, _IOLBF, 0)
    let devices = Array((IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? [])
    guard let digitizer = devices.first(where: isTouchScreen) else { fail("The touch interface did not open.") }
    guard let report = DeviceMode.reportID(digitizer).map({ UInt8($0) }) else { fail("The panel declares no Device Mode, so there is nothing to switch.") }
    // Only write to interfaces that declare the mode: on others the same
    // report could mean anything.
    let others = devices.filter { !isTouchScreen($0) && DeviceMode.reportID($0) == UInt32(report) }

    // Count reports per interface during each step.
    var counts: [String: Int] = [:]
    var maxContacts = 0
    for d in devices {
        let tag = isTouchScreen(d) ? "touch" : "mouse"
        let size = max(hidInt(d, kIOHIDMaxInputReportSizeKey), 64)
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        let ctx = Unmanaged.passRetained(tag as NSString).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(d, buffer, size, { ctx, _, _, _, _, report, len in
            let tag = Unmanaged<NSString>.fromOpaque(ctx!).takeUnretainedValue() as String
            modeprobeCounts?(tag, UnsafeBufferPointer(start: report, count: len))
        }, ctx)
    }
    modeprobeCounts = { tag, bytes in
        counts[tag, default: 0] += 1
        // Report 0x22 ends with the contact count, then 4 padding bytes.
        if tag == "touch", bytes.count >= 6, bytes[0] == 0x22 {
            maxContacts = max(maxContacts, Int(bytes[bytes.count - 5]))
        }
    }
    IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)

    func write(_ d: IOHIDDevice, _ bytes: [UInt8]) -> String {
        let r = IOHIDDeviceSetReport(d, kIOHIDReportTypeFeature, CFIndex(bytes[0]), bytes, bytes.count)
        return String(format: "0x%08x", r)
    }
    func readFeature(_ d: IOHIDDevice, _ id: UInt8) -> String {
        var buf = [UInt8](repeating: 0, count: 64)
        buf[0] = id
        var len = buf.count
        let r = IOHIDDeviceGetReport(d, kIOHIDReportTypeFeature, CFIndex(id), &buf, &len)
        return r == kIOReturnSuccess ? buf.prefix(len).map { String(format: "%02x", $0) }.joined(separator: " ") : String(format: "0x%08x", r)
    }

    let steps: [(String, () -> String)] = [
        ("no change (baseline)", { "" }),
        ("touch interface: mode 2", { write(digitizer, [report, UInt8(DeviceMode.multiTouch), 0]) }),
        ("touch interface: read feature 2, then mode 2", { "feature 2 = " + readFeature(digitizer, 2) + ", " + write(digitizer, [report, UInt8(DeviceMode.multiTouch), 0]) }),
        ("mouse interface: mode 2", { others.isEmpty ? "declares no mode" : others.map { write($0, [report, UInt8(DeviceMode.multiTouch), 0]) }.joined(separator: " ") }),
        ("both interfaces: mode 2", { (others + [digitizer]).map { write($0, [report, UInt8(DeviceMode.multiTouch), 0]) }.joined(separator: " ") }),
        ("touch interface: mode 3", { write(digitizer, [report, 3, 0]) }),
    ]
    let seconds = 5.0
    var results: [(String, Int, Int, Int)] = []

    print("Keep tapping and sliding several fingers on the touch screen for the whole run (\(Int(seconds * Double(steps.count))) s).\n")
    func runStep(_ i: Int) {
        guard i < steps.count else {
            for d in others + [digitizer] { _ = write(d, [report, 0, 0]) }
            print("\nResult (reports received while touching):")
            for (name, t, m, c) in results {
                print("  \(name.padding(toLength: 48, withPad: " ", startingAt: 0)) touch \(t)  mouse \(m)" + (c > 0 ? "  up to \(c) fingers" : ""))
            }
            if let hit = results.first(where: { $0.1 > 0 }) {
                print("\nMulti-touch reports started with: \(hit.0)")
            } else {
                print("\nNo step made the panel send touch reports. It stays single-finger.")
            }
            print("All interfaces were set back to mode 0.")
            exit(0)
        }
        let (name, action) = steps[i]
        let note = action()
        print("[\(i + 1)/\(steps.count)] \(name)" + (note.isEmpty ? "" : "  (\(note))"))
        counts = [:]
        maxContacts = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            results.append((name, counts["touch"] ?? 0, counts["mouse"] ?? 0, maxContacts))
            print("      touch \(counts["touch"] ?? 0)  mouse \(counts["mouse"] ?? 0)")
            runStep(i + 1)
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { runStep(0) }
    print("Starting in 3 seconds...")
    CFRunLoopRun()
    exit(0)
}

var modeprobeCounts: ((String, UnsafeBufferPointer<UInt8>) -> Void)?
