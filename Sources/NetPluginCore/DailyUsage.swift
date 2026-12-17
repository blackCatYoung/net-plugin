import Foundation

/// Traffic attributed to one network name (a Wi-Fi SSID, or a fallback label).
public struct NetworkUsage: Codable, Equatable, Sendable {
    public var downloadedBytes: UInt64
    public var uploadedBytes: UInt64

    public init(downloadedBytes: UInt64 = 0, uploadedBytes: UInt64 = 0) {
        self.downloadedBytes = downloadedBytes
        self.uploadedBytes = uploadedBytes
    }
}

public struct DailyUsage: Codable, Equatable, Sendable {
    /// Local calendar day, formatted as yyyy-MM-dd.
    public var day: String
    public var downloadedBytes: UInt64
    public var uploadedBytes: UInt64
    /// Per-network breakdown. Older saved files do not contain this key.
    public var networks: [String: NetworkUsage]

    public init(
        day: String,
        downloadedBytes: UInt64 = 0,
        uploadedBytes: UInt64 = 0,
        networks: [String: NetworkUsage] = [:]
    ) {
        self.day = day
        self.downloadedBytes = downloadedBytes
        self.uploadedBytes = uploadedBytes
        self.networks = networks
    }

    private enum CodingKeys: String, CodingKey {
        case day
        case downloadedBytes
        case uploadedBytes
        case networks
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        day = try container.decode(String.self, forKey: .day)
        downloadedBytes = try container.decodeIfPresent(UInt64.self, forKey: .downloadedBytes) ?? 0
        uploadedBytes = try container.decodeIfPresent(UInt64.self, forKey: .uploadedBytes) ?? 0
        networks = try container.decodeIfPresent([String: NetworkUsage].self, forKey: .networks) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(day, forKey: .day)
        try container.encode(downloadedBytes, forKey: .downloadedBytes)
        try container.encode(uploadedBytes, forKey: .uploadedBytes)
        try container.encode(networks, forKey: .networks)
    }

    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}

/// Persists today's byte totals so the counters survive relaunches.
/// All access is expected to happen on the main thread.
public final class UsageStore {
    public private(set) var usage: DailyUsage

    private let fileURL: URL?
    private let calendar: Calendar

    public init(fileURL: URL?, calendar: Calendar = .current, now: Date = Date()) {
        self.fileURL = fileURL
        self.calendar = calendar

        let today = DailyUsage.dayKey(for: now, calendar: calendar)
        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode(DailyUsage.self, from: data),
           saved.day == today {
            usage = saved
        } else {
            usage = DailyUsage(day: today)
        }
    }

    /// Resets the counters when the local calendar day changes.
    @discardableResult
    public func rolloverIfNeeded(at date: Date) -> Bool {
        let key = DailyUsage.dayKey(for: date, calendar: calendar)
        guard usage.day != key else { return false }

        usage = DailyUsage(day: key)
        save()
        return true
    }

    public func add(
        downloaded: UInt64,
        uploaded: UInt64,
        network: String? = nil,
        at date: Date
    ) {
        rolloverIfNeeded(at: date)

        usage.downloadedBytes = Self.adding(usage.downloadedBytes, downloaded)
        usage.uploadedBytes = Self.adding(usage.uploadedBytes, uploaded)

        guard let network, !network.isEmpty else { return }
        var entry = usage.networks[network] ?? NetworkUsage()
        entry.downloadedBytes = Self.adding(entry.downloadedBytes, downloaded)
        entry.uploadedBytes = Self.adding(entry.uploadedBytes, uploaded)
        usage.networks[network] = entry
    }

    public func save() {
        guard let fileURL else { return }

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(usage)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Usage persistence is best-effort; live monitoring must keep working.
        }
    }

    private static func adding(_ value: UInt64, _ increment: UInt64) -> UInt64 {
        let (sum, overflow) = value.addingReportingOverflow(increment)
        return overflow ? UInt64.max : sum
    }
}
