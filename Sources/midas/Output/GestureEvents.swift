import CoreGraphics
import Foundation

/// Posts trackpad-style magnify (pinch) gesture events, which apps read as
/// NSEvent magnify events. There is no public API for these: the event type
/// and fields are the private ones Hammerspoon and TouchEvents use. If an app
/// or macOS release ignores them, `"pinch": "keys"` zooms with cmd+= and cmd+-.
enum Magnify {
    private static let gestureType = CGEventType(rawValue: 29)!  // NSEventTypeGesture
    private static let subtypeField = CGEventField(rawValue: 110)!
    private static let magnificationField = CGEventField(rawValue: 113)!
    private static let phaseField = CGEventField(rawValue: 132)!
    private static let rotationField = CGEventField(rawValue: 114)!
    private static let magnifySubtype: Int64 = 8
    private static let rotateSubtype: Int64 = 5

    static func post(_ phase: PinchPhase, magnification: CGFloat, at p: CGPoint) {
        post(phase, subtype: magnifySubtype, field: magnificationField, value: magnification, at: p)
    }

    /// A trackpad rotation step; degrees counterclockwise.
    static func postRotation(_ phase: PinchPhase, degrees: CGFloat, at p: CGPoint) {
        post(phase, subtype: rotateSubtype, field: rotationField, value: degrees, at: p)
    }

    private static func post(_ phase: PinchPhase, subtype: Int64, field: CGEventField, value: CGFloat, at p: CGPoint) {
        guard let e = CGEvent(source: nil) else { return }
        e.type = gestureType
        e.flags = CGEventFlags(rawValue: 0x100)  // as Hammerspoon sets it
        e.location = p
        e.setIntegerValueField(subtypeField, value: subtype)
        e.setDoubleValueField(field, value: Double(value))
        let code: Int64
        switch phase {
        case .began: code = 1
        case .changed: code = 2
        case .ended: code = 4
        }
        e.setIntegerValueField(phaseField, value: code)
        e.post(tap: .cgSessionEventTap)
    }
}
