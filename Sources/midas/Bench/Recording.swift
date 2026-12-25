import CoreGraphics
import Foundation

struct Frame {
    var t: Double
    var contacts: [Contact]
}

/// One intended gesture: what the person meant, and the time span it owns.
struct Episode {
    var intent: String
    var start: Double
    var end: Double
}

struct Trace {
    var name: String
    var size: CGSize
    var frames: [Frame]
    var episodes: [Episode]
}

/// Writes the frames `run --record` sees, in display-local points. Only the
/// owner can read the file: taps on an on-screen keyboard give away what was
/// typed.
final class FrameRecorder {
    private let handle: FileHandle
    private let origin: CGPoint

    init(path: String, bounds: CGRect) throws {
        FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        guard let h = FileHandle(forWritingAtPath: path) else {
            throw ConfigError(description: "cannot write \(path)")
        }
        handle = h
        origin = bounds.origin
        write(String(format: "{\"display\":[%.0f,%.0f]}", bounds.width, bounds.height))
    }

    func record(t: Double, contacts: [Contact]) {
        let c = contacts.map { String(format: "[%d,%.1f,%.1f]", $0.id, $0.point.x - origin.x, $0.point.y - origin.y) }
        write(String(format: "{\"t\":%.4f,\"c\":[", t) + c.joined(separator: ",") + "]}")
    }

    private var failed = false

    private func write(_ line: String) {
        guard !failed else { return }
        do {
            try handle.write(contentsOf: Data((line + "\n").utf8))
        } catch {
            // A full disk must not take the driver down with it.
            failed = true
            print("Recording stopped: \(error.localizedDescription)")
        }
    }
}

/// A recording's intent is its file name up to the first "_" or ".", for
/// example scroll_1.jsonl or three-swipe-up.jsonl.
func intent(ofFile path: String) -> String {
    let base = (path as NSString).lastPathComponent
    return String(base.split(whereSeparator: { $0 == "_" || $0 == "." }).first ?? Substring(base))
}

let knownIntents = ["tap", "double-click", "drag", "scroll", "rightclick", "zoom-in", "zoom-out", "rotate", "long-press"] + GestureActions.gestureNames

func loadRecording(_ path: String, gap: Double = 0.2) throws -> Trace {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    var size = CGSize(width: 1920, height: 1080)
    var frames: [Frame] = []
    for line in text.split(separator: "\n") {
        guard let obj = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
        if let d = obj["display"] as? [NSNumber], d.count == 2 {
            size = CGSize(width: d[0].doubleValue, height: d[1].doubleValue)
        } else if let t = (obj["t"] as? NSNumber)?.doubleValue, let c = obj["c"] as? [[NSNumber]] {
            frames.append(Frame(t: t, contacts: c.filter { $0.count == 3 }.map {
                Contact(id: $0[0].intValue, point: CGPoint(x: $0[1].doubleValue, y: $0[2].doubleValue))
            }))
        }
    }
    let what = intent(ofFile: path)
    // An episode starts at a touch after the fingers had all lifted (an
    // empty frame) for `gap` seconds. A resting finger sends no frames, so
    // silence alone does not end a touch.
    var episodes: [Episode] = []
    var liftedAt: Double? = -.infinity
    for f in frames {
        if f.contacts.isEmpty {
            if liftedAt == nil { liftedAt = f.t }
        } else {
            if let l = liftedAt, f.t - l >= gap || episodes.isEmpty {
                if !episodes.isEmpty { episodes[episodes.count - 1].end = f.t }
                episodes.append(Episode(intent: what, start: f.t, end: .infinity))
            }
            liftedAt = nil
        }
    }
    if !episodes.isEmpty { episodes[episodes.count - 1].end = (frames.last?.t ?? 0) + 1 }
    return Trace(name: (path as NSString).lastPathComponent, size: size, frames: frames, episodes: episodes)
}
