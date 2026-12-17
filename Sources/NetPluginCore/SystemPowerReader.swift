import Foundation

/// Whole-machine power, in watts, from the SMC.
///
/// `PSTR` is Apple's "Total System Power" estimate (display, storage, radios
/// and the SoC together); `PDTR` is the AC input. They are plain `flt` keys, so
/// they read without root on Apple silicon — unlike `powermetrics`. On a
/// laptop `PDTR` also includes battery charging and can read well above PSTR,
/// which is why PSTR is preferred here and PDTR only acts as a fallback.
public enum SystemPowerReader {
    public static func readWatts() -> Double? {
        guard let smc = SMCConnection.open() else { return nil }
        defer { smc.close() }

        if let total = smc.watts(forKey: "PSTR") {
            return total
        }
        return smc.watts(forKey: "PDTR")
    }
}
