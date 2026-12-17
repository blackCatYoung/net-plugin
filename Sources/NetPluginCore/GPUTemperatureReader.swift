import Foundation

/// Reads a GPU temperature from AppleSMC.
///
/// Apple silicon exposes one sensor per GPU core group (`Tg04`, `Tg0C`, …) on
/// the same die, so the hottest readable one is reported — the same rule the
/// CPU reader uses to pick the hottest performance core. Intel Macs keep their
/// GPU sensors under uppercase `TG` keys, which the fallback list covers.
public enum GPUTemperatureReader {
    /// Used only when the SMC key table cannot be enumerated.
    private static let fallbackKeys = [
        "Tg0U", "Tg0X", "Tg0D", "Tg0P",
        "TG0D", "TG0P", "TG0T", "TG0H"
    ]

    private static let lock = NSLock()
    private static var cachedKeys: [String]?

    public static func readCelsius() -> Double? {
        guard let smc = SMCConnection.open() else { return nil }
        defer { smc.close() }

        var hottest: Double?
        for key in keys(using: smc) {
            guard let value = smc.celsius(forKey: key) else { continue }
            hottest = max(hottest ?? 0, value)
        }
        return hottest
    }

    private static func keys(using smc: SMCConnection) -> [String] {
        lock.lock()
        defer { lock.unlock() }

        if let cachedKeys {
            return cachedKeys
        }

        let discovered = smc.keys(withPrefixes: ["Tg", "TG"])
        let keys = discovered.isEmpty ? fallbackKeys : discovered
        cachedKeys = keys
        return keys
    }
}
