import Foundation

/// A split number/unit pair so the UI can style the two parts independently.
public struct TrafficValue: Equatable, Sendable {
    public let number: String
    public let unit: String

    public init(number: String, unit: String) {
        self.number = number
        self.unit = unit
    }

    /// "12.4 MB/s"
    public var text: String {
        "\(number) \(unit)"
    }

    /// "12.4MB/s" — used where horizontal space is tight (the menu bar).
    public var compactText: String {
        "\(number)\(unit)"
    }
}

public enum TrafficFormatter {
    private static let rateUnits = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]
    private static let byteUnits = ["B", "KB", "MB", "GB", "TB"]

    /// Formats a live transfer rate. Binary units (1 KB = 1024 B) are used to
    /// match the counters returned by the kernel.
    public static func rate(_ bytesPerSecond: Double) -> String {
        rateValue(bytesPerSecond).text
    }

    public static func rateValue(_ bytesPerSecond: Double) -> TrafficValue {
        value(for: bytesPerSecond, units: rateUnits, isRate: true)
    }

    /// Formats an accumulated byte count.
    public static func bytes(_ byteCount: UInt64) -> String {
        bytesValue(byteCount).text
    }

    public static func bytes(_ byteCount: Double) -> String {
        bytesValue(byteCount).text
    }

    public static func bytesValue(_ byteCount: UInt64) -> TrafficValue {
        value(for: Double(byteCount), units: byteUnits, isRate: false)
    }

    public static func bytesValue(_ byteCount: Double) -> TrafficValue {
        value(for: byteCount, units: byteUnits, isRate: false)
    }

    private static func value(for rawValue: Double, units: [String], isRate: Bool) -> TrafficValue {
        let safeValue = rawValue.isFinite ? max(0, rawValue) : 0

        if safeValue < 1024 {
            let whole = isRate ? Int(safeValue.rounded()) : Int(safeValue.rounded(.down))
            return TrafficValue(number: "\(whole)", unit: units[0])
        }

        var scaled = safeValue
        var unitIndex = 0
        while scaled >= 1024, unitIndex < units.count - 1 {
            scaled /= 1024
            unitIndex += 1
        }

        var digits: Int
        if isRate {
            digits = scaled < 100 ? 1 : 0
        } else {
            digits = scaled < 10 ? 2 : (scaled < 100 ? 1 : 0)
        }

        var number = formatted(scaled, fractionDigits: digits)

        // 1023.96 KB rounds to "1024.0 KB"; promote it to the next unit instead.
        if let rounded = Double(number), rounded >= 1024, unitIndex < units.count - 1 {
            unitIndex += 1
            scaled = rounded / 1024
            digits = isRate ? (scaled < 100 ? 1 : 0) : (scaled < 10 ? 2 : (scaled < 100 ? 1 : 0))
            number = formatted(scaled, fractionDigits: digits)
        }

        return TrafficValue(number: number, unit: units[unitIndex])
    }

    private static func formatted(_ value: Double, fractionDigits: Int) -> String {
        String(
            format: "%.\(fractionDigits)f",
            locale: Locale(identifier: "en_US_POSIX"),
            value
        )
    }
}
