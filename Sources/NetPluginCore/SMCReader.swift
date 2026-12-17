import Foundation
import IOKit

/// One user-client connection to AppleSMC.
///
/// Opening the connection costs a handful of Mach calls, so a sampler opens a
/// single connection and reads every key it needs through it. Reads succeed
/// without root on Apple silicon; unsupported keys simply return nil.
struct SMCConnection {
    private let handle: io_connect_t

    static func open() -> SMCConnection? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSMC")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else {
            return nil
        }
        return SMCConnection(handle: connection)
    }

    func close() {
        IOServiceClose(handle)
    }

    /// Reads one temperature key in Celsius. Unknown keys, non-temperature
    /// data types and implausible values all return nil.
    func celsius(forKey key: String) -> Double? {
        let code = Self.fourCC(key)
        guard code != 0,
              let info = keyInfo(for: code),
              info.dataSize > 0,
              info.dataSize <= 32,
              let bytes = rawBytes(for: code, size: info.dataSize),
              let value = Self.decode(bytes: bytes, type: info.dataType),
              value.isFinite,
              value > 0,
              value < 130
        else {
            return nil
        }
        return value
    }

    /// Reads one numeric SMC key without a plausibility window.
    ///
    /// Power keys such as `PSTR` are `flt` and can legitimately read close to
    /// zero, so this skips the 0–130 filter `celsius(forKey:)` applies.
    func value(forKey key: String) -> Double? {
        let code = Self.fourCC(key)
        guard code != 0,
              let info = keyInfo(for: code),
              info.dataSize > 0,
              info.dataSize <= 32,
              let bytes = rawBytes(for: code, size: info.dataSize),
              let value = Self.decode(bytes: bytes, type: info.dataType),
              value.isFinite
        else {
            return nil
        }
        return value
    }

    /// Reads one power key in watts. Keys that read zero (desktop Macs without
    /// a battery) or an absurd value are treated as unavailable.
    func watts(forKey key: String) -> Double? {
        guard let value = value(forKey: key), value > 0, value < 2_000 else {
            return nil
        }
        return value
    }

    /// Every four-character key name beginning with one of `prefixes`.
    ///
    /// The SMC key table is walked once per call (a couple of thousand cheap
    /// struct calls, about 20 ms) and must not be called on every sample once
    /// callers have cached the result.
    func keys(withPrefixes prefixes: [String]) -> [String] {
        guard let count = keyCount(), count > 0 else { return [] }
        var names: [String] = []
        names.reserveCapacity(32)

        for index in 0..<count {
            var input = SMCKeyData()
            input.data8 = 8
            input.data32 = UInt32(index)
            guard let output = call(input),
                  output.result == 0,
                  output.key != 0
            else {
                continue
            }
            let name = Self.string(fromFourCC: output.key)
            if prefixes.contains(where: { name.hasPrefix($0) }) {
                names.append(name)
            }
        }
        return names
    }

    private func keyCount() -> Int? {
        let code = Self.fourCC("#KEY")
        guard let info = keyInfo(for: code),
              let bytes = rawBytes(for: code, size: info.dataSize),
              let value = Self.decode(bytes: bytes, type: info.dataType)
        else {
            return nil
        }
        return Int(value)
    }

    private func keyInfo(for key: UInt32) -> SMCKeyInfo? {
        var input = SMCKeyData()
        input.key = key
        input.data8 = 9

        guard let output = call(input),
              output.result == 0
        else {
            return nil
        }
        return output.keyInfo
    }

    private func rawBytes(for key: UInt32, size: UInt32) -> [UInt8]? {
        var input = SMCKeyData()
        input.key = key
        input.data8 = 5
        input.keyInfo.dataSize = size

        guard let output = call(input),
              output.result == 0
        else {
            return nil
        }
        return withUnsafeBytes(of: output.bytes) {
            Array($0.prefix(Int(size)))
        }
    }

    private func call(_ input: SMCKeyData) -> SMCKeyData? {
        var input = input
        var output = SMCKeyData()
        var outputSize = MemoryLayout<SMCKeyData>.size

        let result = IOConnectCallStructMethod(
            handle,
            2,
            &input,
            MemoryLayout<SMCKeyData>.size,
            &output,
            &outputSize
        )
        return result == KERN_SUCCESS ? output : nil
    }

    private static func fourCC(_ string: String) -> UInt32 {
        let bytes = Array(string.utf8)
        guard bytes.count == 4 else { return 0 }
        return (UInt32(bytes[0]) << 24)
            | (UInt32(bytes[1]) << 16)
            | (UInt32(bytes[2]) << 8)
            | UInt32(bytes[3])
    }

    private static func string(fromFourCC code: UInt32) -> String {
        let bytes = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    private static func typeString(_ type: UInt32) -> String {
        string(fromFourCC: type)
    }

    private static func decode(bytes: [UInt8], type: UInt32) -> Double? {
        switch typeString(type) {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            let bits = UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            return Double(Float(bitPattern: bits))

        case "sp78":
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
            return Double(raw) / 256

        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4

        case "ui32":
            guard bytes.count >= 4 else { return nil }
            return Double(
                UInt32(bytes[0]) << 24
                    | UInt32(bytes[1]) << 16
                    | UInt32(bytes[2]) << 8
                    | UInt32(bytes[3])
            )

        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))

        case "ui8":
            return bytes.first.map(Double.init)

        default:
            return nil
        }
    }
}

// AppleSMC's C ABI structure. It must stay exactly 80 bytes: SMCKeyInfo has
// three explicit padding bytes, otherwise Swift lays the struct out as 76
// bytes and every SMC read fails.
private struct SMCVersion {
    var major: UInt8 = 0
    var minor: UInt8 = 0
    var build: UInt8 = 0
    var reserved: UInt16 = 0
    var release: UInt16 = 0
}

private struct SMCPLimit {
    var version: UInt16 = 0
    var length: UInt16 = 0
    var cpu: UInt32 = 0
    var gpu: UInt32 = 0
    var memory: UInt32 = 0
}

private struct SMCKeyInfo {
    var dataSize: UInt32 = 0
    var dataType: UInt32 = 0
    var dataAttributes: UInt8 = 0
    var padding0: UInt8 = 0
    var padding1: UInt8 = 0
    var padding2: UInt8 = 0
}

private struct SMCKeyData {
    var key: UInt32 = 0
    var version = SMCVersion()
    var pLimit = SMCPLimit()
    var keyInfo = SMCKeyInfo()
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    ) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
         0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}
