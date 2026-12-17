import Darwin
import Foundation

/// One two-second CPU observation. Temperatures can be missing on machines
/// where the SMC does not expose a readable sensor; GPU utilization is
/// missing when no IOAccelerator publishes performance statistics; power
/// readings are missing on chips or macOS versions without a known source.
public struct CPUSample: Equatable, Sendable {
    public let date: Date
    public let usage: Double
    public let temperature: Double?
    public let gpuUsage: Double?
    public let gpuTemperature: Double?
    /// Estimated CPU, GPU and whole-SoC watts (IOReport AppleCLPC counters).
    public let cpuPower: Double?
    public let gpuPower: Double?
    public let socPower: Double?
    /// Estimated total system watts (SMC `PSTR`).
    public let systemPower: Double?

    public init(
        date: Date,
        usage: Double,
        temperature: Double?,
        gpuUsage: Double? = nil,
        gpuTemperature: Double? = nil,
        cpuPower: Double? = nil,
        gpuPower: Double? = nil,
        socPower: Double? = nil,
        systemPower: Double? = nil
    ) {
        self.date = date
        self.usage = usage
        self.temperature = temperature
        self.gpuUsage = gpuUsage
        self.gpuTemperature = gpuTemperature
        self.cpuPower = cpuPower
        self.gpuPower = gpuPower
        self.socPower = socPower
        self.systemPower = systemPower
    }
}

extension CPUSample: Codable {
    private enum CodingKeys: String, CodingKey {
        case date
        case usage
        case temperature
        case gpuUsage
        case gpuTemperature
        case cpuPower
        case gpuPower
        case socPower
        case systemPower
    }

    /// Tolerates files written by older versions: any missing optional sensor
    /// decodes as `nil` instead of failing the whole history file.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decode(Date.self, forKey: .date)
        usage = try container.decode(Double.self, forKey: .usage)
        temperature = try container.decodeIfPresent(Double.self, forKey: .temperature)
        gpuUsage = try container.decodeIfPresent(Double.self, forKey: .gpuUsage)
        gpuTemperature = try container.decodeIfPresent(Double.self, forKey: .gpuTemperature)
        cpuPower = try container.decodeIfPresent(Double.self, forKey: .cpuPower)
        gpuPower = try container.decodeIfPresent(Double.self, forKey: .gpuPower)
        socPower = try container.decodeIfPresent(Double.self, forKey: .socPower)
        systemPower = try container.decodeIfPresent(Double.self, forKey: .systemPower)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(date, forKey: .date)
        try container.encode(usage, forKey: .usage)
        try container.encodeIfPresent(temperature, forKey: .temperature)
        try container.encodeIfPresent(gpuUsage, forKey: .gpuUsage)
        try container.encodeIfPresent(gpuTemperature, forKey: .gpuTemperature)
        try container.encodeIfPresent(cpuPower, forKey: .cpuPower)
        try container.encodeIfPresent(gpuPower, forKey: .gpuPower)
        try container.encodeIfPresent(socPower, forKey: .socPower)
        try container.encodeIfPresent(systemPower, forKey: .systemPower)
    }
}

/// Rolling history used by the popover's CPU charts.
public struct CPUHistory {    public private(set) var samples: [CPUSample]
    public let capacity: Int
    public let window: TimeInterval

    public init(
        capacity: Int = 900,
        window: TimeInterval = 30 * 60,
        samples: [CPUSample] = []
    ) {
        self.capacity = max(1, capacity)
        self.window = max(0, window)
        self.samples = []
        replace(with: samples, now: samples.last?.date ?? Date())
    }

    public var latest: CPUSample? {
        samples.last
    }

    public mutating func append(_ sample: CPUSample, now: Date = Date()) {
        guard samples.last.map({ sample.date >= $0.date }) ?? true else { return }
        samples.append(sample)
        prune(now: now)
    }

    public mutating func replace(with newSamples: [CPUSample], now: Date = Date()) {
        samples = newSamples.sorted { $0.date < $1.date }
        prune(now: now)
    }

    public mutating func removeAll() {
        samples.removeAll(keepingCapacity: true)
    }

    private mutating func prune(now: Date) {
        if window > 0 {
            let cutoff = now.addingTimeInterval(-window)
            samples.removeAll { $0.date < cutoff }
        }
        if samples.count > capacity {
            samples.removeFirst(samples.count - capacity)
        }
    }
}

/// Cumulative CPU tick counts from `host_statistics`.
public struct CPUTicks: Equatable, Sendable {
    public let user: UInt64
    public let system: UInt64
    public let idle: UInt64
    public let nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    public var total: UInt64 {
        user + system + idle + nice
    }
}

public enum CPUUsageReader {
    /// Reads aggregate CPU ticks. Returns nil when the Mach call fails.
    public static func read() -> CPUTicks? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
        )

        let result = withUnsafeMutablePointer(to: &load) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, rebound, &count)
            }
        }

        guard result == KERN_SUCCESS else { return nil }
        let ticks = load.cpu_ticks
        return CPUTicks(
            user: UInt64(ticks.0),
            system: UInt64(ticks.1),
            idle: UInt64(ticks.2),
            nice: UInt64(ticks.3)
        )
    }

    /// Percentage of non-idle CPU time between two samples.
    public static func usage(from previous: CPUTicks, to current: CPUTicks) -> Double? {
        guard current.user >= previous.user,
              current.system >= previous.system,
              current.idle >= previous.idle,
              current.nice >= previous.nice
        else {
            return nil
        }

        let user = current.user - previous.user
        let system = current.system - previous.system
        let nice = current.nice - previous.nice
        let idle = current.idle - previous.idle
        let total = user + system + nice + idle
        guard total > 0 else { return nil }

        let busy = user + system + nice
        return min(100, max(0, Double(busy) / Double(total) * 100))
    }
}
