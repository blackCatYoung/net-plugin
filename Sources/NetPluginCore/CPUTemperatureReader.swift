import Foundation

/// Reads a CPU temperature from AppleSMC.
///
/// Apple Silicon exposes per-core sensors such as `Tp0X`. The fallback order
/// prefers those over package/media sensors so the value tracks CPU load.
public enum CPUTemperatureReader {
    private static let candidateKeys = [
        "Tp0X", "Tp0P", "Tp0L", "Tp0H", "Tp0D",
        "Tp05", "Tp01", "Tp0T", "Tp09", "Tp0b",
        "TC0P", "TC0D", "TCMb", "TSCD"
    ]

    public static func readCelsius() -> Double? {
        guard let smc = SMCConnection.open() else { return nil }
        defer { smc.close() }

        for key in candidateKeys {
            if let value = smc.celsius(forKey: key) {
                return value
            }
        }
        return nil
    }
}
