import AppKit
import CoreGraphics
import Foundation

struct DisplayInfo: Equatable {
    /// What stays the same when a display is unplugged and comes back. Its
    /// `id` does not: macOS often hands out a new one.
    struct Hardware: Equatable {
        let vendor: UInt32
        let model: UInt32
        let serial: UInt32
    }

    let id: CGDirectDisplayID
    let name: String
    let hardware: Hardware
    let isBuiltIn: Bool
}

func allDisplays() -> [DisplayInfo] {
    NSScreen.screens.compactMap { s in
        guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let id = n.uint32Value
        return DisplayInfo(id: id, name: s.localizedName,
                           hardware: .init(vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id),
                                           serial: CGDisplaySerialNumber(id)),
                           isBuiltIn: CGDisplayIsBuiltin(id) != 0)
    }
}

/// Decides which display the touch screen is, and finds it again after a
/// replug. It never settles for another display: a touch that has nowhere to
/// go is dropped, not sent to the wrong screen.
struct DisplayPicker {
    /// A display ID, a case-insensitive part of a display name, or nil for
    /// the only external display.
    let query: String?
    private var known: DisplayInfo.Hardware?

    init(query: String?) { self.query = query }

    /// `touchConnected`: without a query, wait for the touch screen before
    /// choosing, so that another monitor is not taken for it.
    mutating func pick(from displays: [DisplayInfo], touchConnected: Bool) -> DisplayInfo? {
        if let known, let same = displays.first(where: { $0.hardware == known }) { return same }
        let found: DisplayInfo?
        if let query, let id = UInt32(query) {
            // Once seen, the ID may since have gone to another display.
            found = known == nil ? displays.first { $0.id == id } : nil
        } else if let query {
            found = displays.first { $0.name.localizedCaseInsensitiveContains(query) }
        } else {
            let external = displays.filter { !$0.isBuiltIn }
            found = known == nil && touchConnected && external.count == 1 ? external[0] : nil
        }
        if let found { known = found.hardware }
        return found
    }

    /// Why nothing was picked, for the person at the terminal.
    func explanation(_ displays: [DisplayInfo], touchConnected: Bool) -> String {
        let list = displays.map { "\($0.name) (\($0.id))" }.joined(separator: ", ")
        if let query { return "No display matches \"\(query)\". Displays: \(list)" }
        if !touchConnected { return "No touch screen is connected. Run: midas probe" }
        return "Cannot tell which display is the touch screen. Pass --display <name|id>, or set \"display\" in the config. Displays: \(list)"
    }
}

/// Maps a contact position (0...1 on each panel axis) to global display coordinates.
struct DisplayMapper {
    let display: CGDirectDisplayID
    /// Degrees. nil means follow the display's current rotation.
    var rotationOverride: Int?

    func point(nx: CGFloat, ny: CGFloat) -> CGPoint {
        // Read the bounds every time so the mapping follows rearranged displays.
        let b = CGDisplayBounds(display)
        let rotation = rotationOverride ?? Int(CGDisplayRotation(display).rounded())
        let (u, v): (CGFloat, CGFloat)
        // The panel reports in its own unrotated axes. The 90 and 270 cases
        // have not been checked on hardware; use --rotate if they are swapped.
        switch ((rotation % 360) + 360) % 360 {
        case 90: (u, v) = (1 - ny, nx)
        case 180: (u, v) = (1 - nx, 1 - ny)
        case 270: (u, v) = (ny, 1 - nx)
        default: (u, v) = (nx, ny)
        }
        // Stay one pixel inside so the point never lands on the next display.
        return CGPoint(x: b.minX + min(u * b.width, b.width - 1),
                       y: b.minY + min(v * b.height, b.height - 1))
    }
}
