import Foundation

/// The small JSON files kept beside a recording: its timeline, and what 精修 did to it.
enum JSONFile {
    /// Nil when there's no such file, or it can't be read (which is logged).
    static func read<Value: Decodable>(_ type: Value.Type, from url: URL) -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: Data(contentsOf: url))
        } catch {
            NSLog("PixSnap could not read \(url.lastPathComponent): \(error)")
            return nil
        }
    }

    /// Replaces the file in one go; a failure is logged.
    static func write(_ value: some Encodable, to url: URL) {
        do {
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            NSLog("PixSnap could not write \(url.lastPathComponent): \(error)")
        }
    }
}
