import Foundation

/// Copies that were made for Folio: what another app sent, and what was dropped or pasted. Only these may be deleted.
/// A file that the reader chose somewhere else is an original and is never touched.
public struct Inbox: Sendable {
    private let folders: [URL]

    public init(folders: [URL]) { self.folders = folders }

    public func owns(_ file: URL) -> Bool {
        let path = Self.parts(file)
        return folders.map(Self.parts).contains { path.count > $0.count && path.starts(with: $0) }
    }

    public func remove(_ file: URL) {
        guard owns(file) else { return }
        try? FileManager.default.removeItem(at: file)
        // A dropped file has a folder of its own.
        let folder = file.deletingLastPathComponent()
        if owns(folder), (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true { try? FileManager.default.removeItem(at: folder) }
    }

    /// Removes copies from a run that ended before they were saved. They are not tried again, because one of them may be the reason it ended.
    /// Whatever came in the last minute belongs to this launch and stays.
    public func removeLeftovers(now: Date = Date()) -> Int {
        var count = 0
        for folder in folders {
            for item in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.addedToDirectoryDateKey])) ?? [] {
                let values = try? item.resourceValues(forKeys: [.addedToDirectoryDateKey])
                guard let came = values?.addedToDirectoryDate, now.timeIntervalSince(came) > 60 else { continue }
                if (try? FileManager.default.removeItem(at: item)) != nil { count += 1 }
            }
        }
        return count
    }

    /// Without "..", and the same for /var and /private/var.
    private static func parts(_ url: URL) -> [String] { url.standardizedFileURL.resolvingSymlinksInPath().pathComponents }
}
