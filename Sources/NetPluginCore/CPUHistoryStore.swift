import Foundation

/// Persists a chart history so the popover can show the last thirty minutes
/// again after the app is quit or relaunched.
///
/// The file is a plain JSON array of the sample type. Writes are atomic and
/// are throttled by `NetworkMonitor` (every thirty seconds and on quit), so a
/// force-quit loses at most the last half minute. Corrupt or unreadable files
/// are treated as empty rather than failing the app.
public struct JSONHistoryStore<Element: Codable & Sendable>: Sendable {
    public let fileURL: URL?

    public init(fileURL: URL?) {
        self.fileURL = fileURL
    }

    public func load() -> [Element] {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL),
              let elements = try? JSONDecoder().decode([Element].self, from: data)
        else {
            return []
        }
        return elements
    }

    public func save(_ elements: [Element]) {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(elements)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Persistence is best-effort: the charts keep working in memory.
        }
    }
}

public typealias CPUHistoryStore = JSONHistoryStore<CPUSample>
public typealias SpeedHistoryStore = JSONHistoryStore<SpeedSample>
