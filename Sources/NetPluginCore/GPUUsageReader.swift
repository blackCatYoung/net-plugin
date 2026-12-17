import Foundation
import IOKit

/// Reads live GPU utilization from the `IOAccelerator` driver statistics that
/// macOS publishes in the IORegistry. No root privileges and no Metal workload
/// are needed; when the driver does not expose the counters the reader returns
/// nil and the UI hides the GPU series.
public enum GPUUsageReader {
    /// Registry classes that can carry GPU performance statistics. Apple silicon
    /// usually exposes `IOAccelerator`, Intel Macs may only have `AGXAccelerator`
    /// or the vendor accelerator subclass.
    private static let acceleratorClasses = ["IOAccelerator", "AGXAccelerator"]

    /// Keys that hold a utilization percentage, in decreasing order of
    /// preference. `Device Utilization %` is the whole-GPU busy figure; the
    /// renderer/tiler counters are fallbacks for older drivers.
    private static let utilizationKeys = [
        "Device Utilization %",
        "GPU Utilization %",
        "Renderer Utilization %",
        "Tiler Utilization %"
    ]

    /// Highest utilization across every accelerator in the machine, clamped to
    /// 0...100. Returns nil when no accelerator publishes the counters.
    public static func read() -> Double? {
        var best: Double?

        for className in acceleratorClasses {
            guard let matching = IOServiceMatching(className) else { continue }
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS
            else {
                continue
            }
            defer { IOObjectRelease(iterator) }

            while true {
                let service = IOIteratorNext(iterator)
                guard service != 0 else { break }
                defer { IOObjectRelease(service) }

                guard let statistics = performanceStatistics(for: service),
                      let utilization = utilization(from: statistics)
                else {
                    continue
                }
                best = max(best ?? 0, utilization)
            }
        }

        return best
    }

    /// Extracts a utilization percentage from one `PerformanceStatistics`
    /// dictionary. Exposed for tests.
    static func utilization(from statistics: [String: Any]) -> Double? {
        for key in utilizationKeys {
            guard let value = number(statistics[key]) else { continue }
            return min(100, max(0, value))
        }
        return nil
    }

    private static func performanceStatistics(for service: io_service_t) -> [String: Any]? {
        guard let property = IORegistryEntryCreateCFProperty(
            service,
            "PerformanceStatistics" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return property as? [String: Any]
    }

    private static func number(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber:
            return number.doubleValue
        case let text as String:
            let cleaned = text
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "%", with: "")
            return Double(cleaned)
        default:
            return nil
        }
    }
}
