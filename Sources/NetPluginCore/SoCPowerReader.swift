import Foundation
import IOKit

/// Estimated power draw of the SoC. Any field can be missing when the running
/// macOS does not expose the counters this Mac's chip needs.
public struct SoCPowerSample: Equatable, Sendable {
    public let cpu: Double?
    public let gpu: Double?
    public let ane: Double?
    public let dram: Double?
    /// The whole SoC (CPU + GPU + ANE + DRAM + other on-die rails).
    public let package: Double?

    public init(
        cpu: Double? = nil,
        gpu: Double? = nil,
        ane: Double? = nil,
        dram: Double? = nil,
        package: Double? = nil
    ) {
        self.cpu = cpu
        self.gpu = gpu
        self.ane = ane
        self.dram = dram
        self.package = package
    }
}

/// Sudoless CPU/GPU/SoC power from IOReport's AppleCLPC energy counters.
///
/// macOS 27 froze the documented `"Energy Model"` channels — refreshing them
/// now requires Apple's private `com.apple.private.pmgr.nrg.reporting`
/// entitlement, which is why `powermetrics` still works and `sudo` does not.
/// The AppleCLPC driver itself keeps publishing aggregate energy counters, and
/// IOReport lets a process subscribe to those hidden channels without root
/// (this is the same approach macmon uses). Counters are cumulative
/// nanojoules, so power is `Δenergy / Δtime`.
///
/// The channel ids are a per-SoC, per-OS catalog: the table below was
/// generated from macOS 27.2, and the indices moved between macOS 26 and 27.
/// Any other chip or OS version reports unsupported instead of guessing.
public enum SoCPowerReader {
    /// False when this Mac/OS pair has no known channel catalog, so callers can
    /// show a dash instead of "collecting…" forever.
    public static var isSupported: Bool { backend.isSupported }

    /// Returns nil on the first call (only a baseline exists yet) and whenever
    /// the counters cannot be read.
    public static func read() -> SoCPowerSample? { backend.read() }

    /// Drops the current baseline. Counters keep accumulating while the Mac is
    /// asleep, so the next call after a wake must not diff across the gap.
    public static func reset() { backend.reset() }

    private static let backend = CLPCBackend()
}

private final class CLPCBackend {
    // MARK: IOReport

    private typealias CreateSubscriptionFn = @convention(c) (
        UnsafeRawPointer?,
        CFMutableDictionary?,
        UnsafeMutablePointer<CFMutableDictionary?>?,
        UInt64,
        UnsafeRawPointer?
    ) -> CFMutableArray?
    private typealias CreateSamplesFn = @convention(c) (
        CFMutableArray?,
        CFMutableDictionary?,
        UnsafeRawPointer?
    ) -> CFDictionary?
    private typealias StringGetter = @convention(c) (CFDictionary?) -> CFString?
    private typealias ValueGetter = @convention(c) (CFDictionary?, Int32) -> Int64

    private struct ChipKeys {
        let bundle: String
        let cpu: UInt32
        let gpu: UInt32
        let ane: UInt32
        let ram: UInt32
        let dcs: UInt32
        let chip: UInt32
    }

    /// Aggregate channel indices inside AppleCLPC's "Energy Counters" group on
    /// macOS 27. macOS 26 and earlier used different indices, so the catalog is
    /// version-gated below.
    private static let indices: (cpu: UInt32, gpu: UInt32, ane: UInt32, ram: UInt32, dcs: UInt32, chip: UInt32) =
        (cpu: 16, gpu: 25, ane: 24, ram: 26, dcs: 27, chip: 9)

    /// Generated from macOS 27.2 (26B123); `cpu`/`gpu`/`ane` are stable across
    /// macOS 27.0–27.2, `ram`/`dcs`/`chip` are the 27.2 ids.
    private static let catalog: [ChipKeys] = [
        ChipKeys(bundle: "com.apple.driver.AppleT6000CLPCv3", cpu: 0x4747_9059, gpu: 0x4519_bf1e, ane: 0x9aaa_17f8, ram: 0xd6ca_0cfb, dcs: 0x05ca_c729, chip: 0x3c7a_f4b5),
        ChipKeys(bundle: "com.apple.driver.AppleT6002CLPC", cpu: 0xb501_816b, gpu: 0x9e2c_3e8b, ane: 0x14d5_a574, ram: 0x7670_4b08, dcs: 0x2d7b_7fb2, chip: 0xe16c_1380),
        ChipKeys(bundle: "com.apple.driver.AppleT6020CLPC", cpu: 0xe301_cd75, gpu: 0x8f34_cc7a, ane: 0x7415_fb0f, ram: 0x2624_4bb6, dcs: 0x5f31_a20f, chip: 0x9877_104c),
        ChipKeys(bundle: "com.apple.driver.AppleT6022CLPC", cpu: 0x76f5_fd21, gpu: 0x9062_4499, ane: 0x3c09_7307, ram: 0xe8f2_ddf9, dcs: 0xfa86_5a91, chip: 0xef56_ddf3),
        ChipKeys(bundle: "com.apple.driver.AppleT6030CLPC", cpu: 0xbe03_a01a, gpu: 0x472d_6c9c, ane: 0xb899_0c38, ram: 0x2380_9c0f, dcs: 0xb594_4c6a, chip: 0xd9ac_8450),
        ChipKeys(bundle: "com.apple.driver.AppleT6031CLPC", cpu: 0xd81e_0084, gpu: 0x1085_f98b, ane: 0x313a_3be1, ram: 0x65ff_699d, dcs: 0x10cb_1f6a, chip: 0xfc3f_ce99),
        ChipKeys(bundle: "com.apple.driver.AppleT6032CLPC", cpu: 0xf4a2_1308, gpu: 0x85e8_0513, ane: 0x63dc_8e25, ram: 0x63dc_aae5, dcs: 0x8cc1_3c13, chip: 0xfaa8_ecc3),
        ChipKeys(bundle: "com.apple.driver.AppleT6041CLPC", cpu: 0x263c_f1f0, gpu: 0x22e4_cf59, ane: 0x7849_fb5c, ram: 0xfe93_2624, dcs: 0x8fc8_575c, chip: 0xf708_48a3),
        ChipKeys(bundle: "com.apple.driver.AppleT6050CLPC", cpu: 0xd3ab_60bb, gpu: 0x27cd_4ce5, ane: 0x8c0f_1c59, ram: 0xf3c8_1737, dcs: 0x3d89_affa, chip: 0x958c_fda5),
        ChipKeys(bundle: "com.apple.driver.AppleT6050dCLPC", cpu: 0x18b3_010e, gpu: 0xedec_a11a, ane: 0x188b_d883, ram: 0xa331_96f9, dcs: 0x0b3c_717e, chip: 0x9ee7_9a95),
        ChipKeys(bundle: "com.apple.driver.AppleT8103CLPCv3", cpu: 0x2cdd_31f2, gpu: 0x21be_cf42, ane: 0x0667_fb81, ram: 0xc0c2_0839, dcs: 0x31d3_e1e7, chip: 0xd685_8d06),
        ChipKeys(bundle: "com.apple.driver.AppleT8112CLPC", cpu: 0xb543_5137, gpu: 0x638d_9d52, ane: 0xea08_9c36, ram: 0x8b6e_0faa, dcs: 0x9a6e_145a, chip: 0x824b_cad4),
        ChipKeys(bundle: "com.apple.driver.AppleT8122CLPC", cpu: 0x54b5_1c99, gpu: 0xce2d_d9dc, ane: 0x960a_fe2f, ram: 0x0b96_41d3, dcs: 0x0d80_2b66, chip: 0x9709_cb31),
        ChipKeys(bundle: "com.apple.driver.AppleT8132CLPC", cpu: 0x4a85_4d94, gpu: 0x3b3e_3b79, ane: 0x1ff4_a9ec, ram: 0x9a44_d225, dcs: 0xe340_48d2, chip: 0x6ab9_90d0),
        ChipKeys(bundle: "com.apple.driver.AppleT8140CLPC", cpu: 0x9bf5_4436, gpu: 0xef70_589c, ane: 0x569d_941b, ram: 0x035f_5005, dcs: 0x5344_2391, chip: 0x7f14_616c),
        ChipKeys(bundle: "com.apple.driver.AppleT8142CLPC", cpu: 0x4370_8744, gpu: 0x6a01_0933, ane: 0xbc5e_fdf0, ram: 0xe136_33aa, dcs: 0x2b8d_7fec, chip: 0xa65a_b9a8),
        ChipKeys(bundle: "com.apple.driver.AppleT8152CLPC", cpu: 0x485d_4bfc, gpu: 0x1178_4654, ane: 0x9380_c6bb, ram: 0xe17c_13bf, dcs: 0x4e80_dc41, chip: 0xf6ed_063b),
    ]

    /// macmon's channel descriptor encoding: `(3 << 56) | ('n' << 32)` selects
    /// the nanojoule unit, and `1 | (2 << 16) | (1 << 32)` marks a one-element
    /// simple counter.
    private static let nanojouleUnit: Int64 = (3 << 56) | (118 << 32)
    private static let channelType: Int64 = 1 | (2 << 16) | (1 << 32)

    private let lock = NSLock()
    private var prepared = false
    private var supported = false
    private var library: UnsafeMutableRawPointer?
    private var subscription: CFMutableArray?
    private var subscribedChannels: CFMutableDictionary?
    private var createSamples: CreateSamplesFn?
    private var channelName: StringGetter?
    private var channelUnit: StringGetter?
    private var channelValue: ValueGetter?
    private var previousValues: [String: Int64] = [:]
    private var previousTimestamp: UInt64 = 0

    var isSupported: Bool {
        lock.lock()
        defer { lock.unlock() }
        prepare()
        return supported
    }

    func read() -> SoCPowerSample? {
        lock.lock()
        defer { lock.unlock() }
        prepare()

        guard supported,
              let createSamples,
              let subscription,
              let subscribedChannels,
              let sample = createSamples(subscription, subscribedChannels, nil),
              let rawChannels = CFDictionaryGetValue(
                  sample,
                  Unmanaged.passUnretained("IOReportChannels" as CFString).toOpaque()
              )
        else {
            return nil
        }

        let channels = unsafeBitCast(rawChannels, to: CFArray.self)
        var values: [String: Int64] = [:]
        var units: [String: String] = [:]
        for index in 0..<CFArrayGetCount(channels) {
            guard let pointer = CFArrayGetValueAtIndex(channels, index) else { continue }
            let channel = Unmanaged<CFDictionary>
                .fromOpaque(UnsafeMutableRawPointer(mutating: pointer))
                .takeUnretainedValue()
            guard let name = channelName?(channel),
                  let unit = channelUnit?(channel)
            else {
                continue
            }
            let key = name as String
            values[key] = channelValue?(channel, 0) ?? 0
            units[key] = unit as String
        }

        let now = DispatchTime.now().uptimeNanoseconds
        let firstRead = previousValues.isEmpty
        var result: SoCPowerSample?

        if !firstRead, now > previousTimestamp {
            let duration = Double(now - previousTimestamp) / 1_000_000_000
            if duration > 0.05, duration < 60 {
                func watts(_ name: String) -> Double? {
                    guard let value = values[name],
                          let previous = previousValues[name],
                          value >= previous
                    else {
                        return nil
                    }
                    let divisor: Double
                    switch units[name] {
                    case "nJ": divisor = 1e9
                    case "uJ": divisor = 1e6
                    case "mJ": divisor = 1e3
                    default: return nil
                    }
                    let watts = Double(value - previous) / divisor / duration
                    return watts.isFinite ? watts : nil
                }
                result = SoCPowerSample(
                    cpu: watts("CPU"),
                    gpu: watts("GPU"),
                    ane: watts("ANE"),
                    dram: watts("DRAM"),
                    package: watts("Package")
                )
            }
        }

        previousValues = values
        previousTimestamp = now
        return result
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        previousValues.removeAll()
        previousTimestamp = 0
    }

    // MARK: Setup

    private func prepare() {
        guard !prepared else { return }
        prepared = true

        // The catalog is generated from 27.2; older 27.x used different
        // DRAM/DCS/package ids, and macOS 26 used different indices entirely.
        let version = ProcessInfo.processInfo.operatingSystemVersion
        guard version.majorVersion == 27, version.minorVersion >= 2 else { return }

        guard let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return }
        self.library = library

        guard let create = Self.resolve(library, "IOReportCreateSubscription", as: CreateSubscriptionFn.self),
              let samples = Self.resolve(library, "IOReportCreateSamples", as: CreateSamplesFn.self),
              let name = Self.resolve(library, "IOReportChannelGetChannelName", as: StringGetter.self),
              let unit = Self.resolve(library, "IOReportChannelGetUnitLabel", as: StringGetter.self),
              let value = Self.resolve(library, "IOReportSimpleGetIntegerValue", as: ValueGetter.self),
              let (chip, entryID) = Self.matchCLPC()
        else {
            return
        }

        let names = ["CPU", "GPU", "ANE", "DRAM", "DCS", "Package"]
        let keys = [chip.cpu, chip.gpu, chip.ane, chip.ram, chip.dcs, chip.chip]
        let indexes = [
            Self.indices.cpu, Self.indices.gpu, Self.indices.ane,
            Self.indices.ram, Self.indices.dcs, Self.indices.chip
        ]

        let channels = NSMutableArray()
        for index in 0..<names.count {
            let identifier = (UInt64(indexes[index]) << 32) | UInt64(keys[index])
            channels.add(makeChannel(driverID: entryID, channelID: identifier, name: names[index]))
        }
        let desired: NSMutableDictionary = ["IOReportChannels": channels]

        var subscribed: CFMutableDictionary?
        guard let subscription = create(nil, desired as CFMutableDictionary, &subscribed, 0, nil) else {
            return
        }

        self.subscription = subscription
        self.subscribedChannels = subscribed
        self.createSamples = samples
        self.channelName = name
        self.channelUnit = unit
        self.channelValue = value
        supported = true
    }

    private func makeChannel(driverID: UInt64, channelID: UInt64, name: String) -> NSDictionary {
        let info: NSDictionary = ["IOReportChannelUnit": NSNumber(value: Self.nanojouleUnit)]
        let legend: NSArray = [
            NSNumber(value: channelID),
            NSNumber(value: Self.channelType),
            name
        ]
        return [
            "DriverID": NSNumber(value: driverID),
            "DriverName": "AppleCLPC",
            "IOReportGroupName": "CLPC",
            "IOReportSubGroupName": "Energy Counters",
            "IOReportChannelInfo": info,
            "LegendChannel": legend
        ]
    }

    private static func matchCLPC() -> (ChipKeys, UInt64)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("AppleCLPC"),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }

            var entryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS,
                  let property = IORegistryEntryCreateCFProperty(
                      service,
                      "CFBundleIdentifier" as CFString,
                      kCFAllocatorDefault,
                      0
                  )?.takeRetainedValue() as? String,
                  let chip = catalog.first(where: { $0.bundle == property })
            else {
                continue
            }
            return (chip, entryID)
        }
        return nil
    }

    private static func resolve<T>(_ handle: UnsafeMutableRawPointer, _ name: String, as type: T.Type) -> T? {
        guard let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: T.self)
    }
}
