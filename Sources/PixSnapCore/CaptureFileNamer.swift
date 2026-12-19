import Foundation

/// Names saved captures like "PixSnap 2026-10-27 14.32.05.png", and recordings like
/// "PixSnap 录屏 2026-10-27 14.32.05.mp4", adding " (2)", " (3)"… on collisions.
public enum CaptureFileNamer {
    /// What goes between "PixSnap" and the time in a recording's name.
    public static let recordingLabel = "录屏"

    public static func baseName(for date: Date, label: String? = nil, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return ["PixSnap", label, formatter.string(from: date)].compactMap { $0 }.joined(separator: " ")
    }

    public static func uniqueURL(
        in folder: URL,
        for date: Date,
        label: String? = nil,
        pathExtension: String = "png",
        timeZone: TimeZone = .current,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        let base = baseName(for: date, label: label, timeZone: timeZone)
        var url = folder.appendingPathComponent("\(base).\(pathExtension)")
        var counter = 2
        while fileExists(url) {
            url = folder.appendingPathComponent("\(base) (\(counter)).\(pathExtension)")
            counter += 1
        }
        return url
    }

    /// `title` as a file name: without the characters that mean something in a path, and not
    /// hidden or too long.
    public static func fileName(from title: String) -> String {
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/:").union(.newlines)).joined(separator: "-")
        // A name may take 255 bytes; 60 characters leaves room for emoji and an extension.
        return String(name.drop { $0 == "." }.prefix(60))
    }
}
