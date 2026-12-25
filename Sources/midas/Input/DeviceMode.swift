import Foundation
import IOKit
import IOKit.hid

/// Touch screens in the Windows style declare a Device Configuration collection
/// (page 0x0D, usage 0x0E) with a Device Mode feature (usage 0x52). Many start
/// in mode 0, where touches arrive only as absolute-mouse reports, and switch
/// to full multi-touch reports once the host writes mode 2. Windows does that;
/// macOS does not.
enum DeviceMode {
    static let multiTouch = 2

    /// Report ID of the Device Mode feature, or nil if the device has none.
    static func reportID(_ device: IOHIDDevice) -> UInt32? {
        let match = [kIOHIDElementUsagePageKey: 0x0D, kIOHIDElementUsageKey: 0x52] as CFDictionary
        let found = IOHIDDeviceCopyMatchingElements(device, match, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] ?? []
        guard let e = found.first(where: { IOHIDElementGetType($0) == kIOHIDElementTypeFeature }) else { return nil }
        return IOHIDElementGetReportID(e)
    }

    /// Feature report bytes, report ID first.
    static func get(_ device: IOHIDDevice, _ id: UInt32) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: 64)
        buf[0] = UInt8(id)
        var len = buf.count
        let r = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, CFIndex(id), &buf, &len)
        return r == kIOReturnSuccess ? Array(buf.prefix(len)) : nil
    }

    /// Writes `mode` into the first byte after the report ID and keeps the rest.
    /// Returns the previous mode, or nil if the write failed.
    @discardableResult
    static func set(_ device: IOHIDDevice, mode: Int) -> (old: Int?, status: IOReturn)? {
        guard let id = reportID(device) else { return nil }
        // Some panels answer the read with unrelated bytes (one returned a USB
        // string descriptor), so only trust a reply that starts with the ID.
        let current = get(device, id).flatMap { $0.count >= 3 && $0[0] == UInt8(id) ? $0 : nil }
        // Device Mode then Device Identifier, one byte each.
        let report: [UInt8] = [UInt8(id), UInt8(mode), current?[2] ?? 0]
        let old = current.map { Int($0[1]) }
        let r = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, CFIndex(id), report, report.count)
        return (old, r)
    }
}

func hex(_ bytes: UnsafeBufferPointer<UInt8>) -> String {
    bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
}
