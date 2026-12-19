import Foundation

extension FileManager {
    /// Has `write` make a file somewhere temporary on the same disk, then puts it at `url`, taking
    /// the place of anything there. If it fails or is cancelled, what was at `url` is untouched.
    public nonisolated(nonsending) func replaceFile(at url: URL, writing write: (URL) async throws -> Void) async throws {
        let folder = try self.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? removeItem(at: folder) }
        let temporary = folder.appendingPathComponent(url.lastPathComponent)
        try await write(temporary)
        if fileExists(atPath: url.path) {
            _ = try replaceItemAt(url, withItemAt: temporary)
        } else {
            try moveItem(at: temporary, to: url)
        }
    }
}
