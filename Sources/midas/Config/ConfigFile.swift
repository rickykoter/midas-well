import Darwin
import Foundation

struct ConfigError: Error, CustomStringConvertible {
    let description: String
}

/// Reads the config file and edits single settings in it, keeping the rest.
enum ConfigFile {
    static var defaultPath: String {
        (NSHomeDirectory() as NSString).appendingPathComponent(".config/midas/gestures.json")
    }

    static func ensureExists(at path: String) throws {
        guard !FileManager.default.fileExists(atPath: path) else { return }
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try GestureActions.defaultFile.write(toFile: path, atomically: true, encoding: .utf8)
    }

    /// The config can press keys and run commands, so it is only read if no
    /// other user of this Mac could have written it.
    static func read(_ path: String) throws -> [String: Any] {
        let file = resolved(path)
        for p in [file, (file as NSString).deletingLastPathComponent] {
            var info = stat()
            guard stat(p, &info) == 0 else { throw ConfigError(description: "\(p): \(String(cString: strerror(errno)))") }
            guard info.st_uid == geteuid() || info.st_uid == 0 else {
                throw ConfigError(description: "\(p) belongs to another user, so it is not used")
            }
            guard info.st_mode & (S_IWGRP | S_IWOTH) == 0 else {
                throw ConfigError(description: "\(p) can be changed by other users, so it is not used. Run: chmod go-w \"\(p)\"")
            }
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: file))
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ConfigError(description: "\(path): expected a JSON object")
        }
        return json
    }

    static func set(_ key: String, to value: Any, at path: String) throws {
        try ensureExists(at: path)
        var json = try read(path)
        json[key] = value
        let out = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        // Write through a symlink (a dotfiles repo, say) instead of replacing it.
        try out.write(to: URL(fileURLWithPath: resolved(path)), options: .atomic)
    }

    /// When the file last changed, or nil if it does not exist.
    static func modified(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: resolved(path)))?[.modificationDate] as? Date
    }

    private static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }
}
