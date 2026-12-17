import Foundation

public struct SpeedSample: Equatable, Sendable, Codable {
    public let date: Date
    /// Bytes per second.
    public let download: Double
    /// Bytes per second.
    public let upload: Double

    public init(date: Date, download: Double, upload: Double) {
        self.date = date
        self.download = download
        self.upload = upload
    }
}

/// A fixed-length, time-bounded rolling history of speed samples.
public struct SpeedHistory {
    public let capacity: Int
    public let window: TimeInterval
    public private(set) var samples: [SpeedSample]

    public init(capacity: Int = 900, window: TimeInterval = 30 * 60, samples: [SpeedSample] = []) {
        self.capacity = max(1, capacity)
        self.window = max(1, window)
        self.samples = samples
        trim(now: samples.last?.date ?? Date())
    }

    public var latest: SpeedSample? {
        samples.last
    }

    public mutating func append(_ sample: SpeedSample, now: Date? = nil) {
        if let lastDate = samples.last?.date, sample.date < lastDate {
            return
        }

        samples.append(sample)
        trim(now: now ?? sample.date)
    }

    public mutating func removeAll() {
        samples.removeAll(keepingCapacity: true)
    }

    /// Replaces the history, for example when restoring a demo preview.
    public mutating func replace(with newSamples: [SpeedSample], now: Date? = nil) {
        samples = newSamples.sorted { $0.date < $1.date }
        trim(now: now ?? samples.last?.date ?? Date())
    }

    private mutating func trim(now: Date) {
        let cutoff = now.addingTimeInterval(-window)
        if let first = samples.first, first.date < cutoff {
            samples.removeAll { $0.date < cutoff }
        }

        if samples.count > capacity {
            samples.removeFirst(samples.count - capacity)
        }
    }
}
