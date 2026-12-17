import Foundation

/// Display-time smoothing for the charts.
///
/// The monitor samples every two seconds, so a thirty-minute window holds 900
/// points squeezed into roughly 145 points of width. Drawing them all produces
/// a dense, spiky line. The charts therefore resample the stored points onto a
/// uniform time grid and run a symmetric Gaussian filter over each grid slot:
/// high-frequency jitter (2–5 s) disappears, a load that lasts longer than the
/// kernel radius still shows up as a rounded bump, and because the kernel is
/// symmetric no artificial delay is introduced. Stored history is untouched.
public enum ChartSmoother {
    /// Grid spacing and Gaussian sigma, both in seconds.
    public struct Options: Equatable, Sendable {
        public let step: TimeInterval
        public let sigma: TimeInterval

        public init(step: TimeInterval, sigma: TimeInterval) {
            self.step = step
            self.sigma = sigma
        }
    }

    /// - Parameters:
    ///   - points: ascending-per-time samples; `nil` values are skipped when
    ///     averaging and leave a hole when a whole kernel window is empty.
    ///   - step: spacing of the output grid.
    ///   - sigma: Gaussian standard deviation; the kernel is truncated at 3σ.
    ///   - window: only the most recent `window` seconds are returned.
    /// - Returns: ascending grid points, one every `step` seconds, ending at
    ///   `now`. A point is `nil` when less than 35 % of the peak kernel weight
    ///   came from non-`nil` samples, so missing readings become visible gaps
    ///   instead of a straight line bridging them.
    public static func smooth(
        _ points: [(date: Date, value: Double?)],
        step: TimeInterval,
        sigma: TimeInterval,
        window: TimeInterval,
        now: Date
    ) -> [(date: Date, value: Double?)] {
        guard !points.isEmpty, step > 0, sigma > 0, window > 0 else { return [] }

        let sorted = points.sorted { $0.date < $1.date }
        let dates = sorted.map(\.date)
        let values = sorted.map(\.value)
        let cutoff = now.addingTimeInterval(-window)
        let radius = sigma * 3

        var output: [(date: Date, value: Double?)] = []
        output.reserveCapacity(Int(window / step) + 1)

        var slot = now
        while slot >= cutoff {
            let lower = slot.addingTimeInterval(-radius)
            let start = lowerBound(of: lower, in: dates)

            var weighted = 0.0
            var weightSum = 0.0
            var index = start
            while index < dates.count {
                let date = dates[index]
                let offset = date.timeIntervalSince(slot)
                if offset > radius { break }
                let weight = exp(-(offset * offset) / (2 * sigma * sigma))
                if let value = values[index] {
                    weighted += value * weight
                    weightSum += weight
                }
                index += 1
            }

            if weightSum > 0, weightSum >= 0.35 {
                output.append((slot, weighted / weightSum))
            } else {
                output.append((slot, nil))
            }
            slot = slot.addingTimeInterval(-step)
        }

        return output.reversed()
    }

    private static func lowerBound(of target: Date, in dates: [Date]) -> Int {
        var low = 0
        var high = dates.count
        while low < high {
            let middle = (low + high) / 2
            if dates[middle] < target {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }
}
