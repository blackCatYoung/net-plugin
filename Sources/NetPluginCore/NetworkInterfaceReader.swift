import Darwin
import Foundation

public struct InterfaceCounters: Equatable, Sendable {
    public var received: UInt64
    public var sent: UInt64

    public init(received: UInt64, sent: UInt64) {
        self.received = received
        self.sent = sent
    }
}

public enum NetworkInterfaceReader {
    /// Physical interfaces on macOS: Ethernet/Wi-Fi/USB tethering (`en*`) and
    /// cellular (`pdp_ip*`). Virtual interfaces such as `utun*`, `bridge*` and
    /// `awdl*` are skipped so VPN and AirDrop traffic is not counted twice.
    public static func isPhysicalInterface(_ name: String) -> Bool {
        name.hasPrefix("en") || name.hasPrefix("pdp_ip")
    }

    /// Reads the kernel's cumulative per-interface byte counters.
    ///
    /// `getifaddrs` exposes the legacy 32-bit `if_data` layout on macOS, which
    /// wraps every 4 GiB and is easy to misread as `if_data64`. Use the
    /// routing socket's `NET_RT_IFLIST2` records instead. Their counters are
    /// nominally 64-bit, but some drivers only keep the low 32 bits; `deltas`
    /// handles that wrap.
    public static func read() -> [String: InterfaceCounters] {
        if let counters = readViaRoutingSocket(), !counters.isEmpty {
            return counters
        }
        return readViaGetifaddrs()
    }

    private static func readViaRoutingSocket() -> [String: InterfaceCounters]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else {
            return nil
        }

        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: length,
            alignment: MemoryLayout<if_msghdr2>.alignment
        )
        defer { buffer.deallocate() }

        var actualLength = length
        guard sysctl(&mib, 6, buffer, &actualLength, nil, 0) == 0 else {
            return nil
        }

        var result: [String: InterfaceCounters] = [:]
        var offset = 0

        while offset + MemoryLayout<if_msghdr>.size <= actualLength {
            let header = buffer.advanced(by: offset).load(as: if_msghdr.self)
            let messageLength = Int(header.ifm_msglen)
            guard messageLength > 0, offset + messageLength <= actualLength else {
                break
            }

            if Int32(header.ifm_type) == RTM_IFINFO2 {
                let message = buffer.advanced(by: offset).load(as: if_msghdr2.self)
                var nameBuffer = [CChar](repeating: 0, count: Int(IFNAMSIZ))

                if if_indextoname(UInt32(message.ifm_index), &nameBuffer) != nil {
                    let name = String(cString: nameBuffer)
                    if isPhysicalInterface(name) {
                        let existing = result[name] ?? InterfaceCounters(received: 0, sent: 0)
                        result[name] = InterfaceCounters(
                            received: existing.received + UInt64(message.ifm_data.ifi_ibytes),
                            sent: existing.sent + UInt64(message.ifm_data.ifi_obytes)
                        )
                    }
                }
            }

            offset += messageLength
        }

        return result
    }

    /// Fallback for systems where the routing socket query is unavailable.
    /// The counters here are 32-bit, but still better than showing nothing.
    private static func readViaGetifaddrs() -> [String: InterfaceCounters] {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else {
            return [:]
        }
        defer { freeifaddrs(addresses) }

        var result: [String: InterfaceCounters] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first

        while let pointer = cursor {
            let interface = pointer.pointee
            cursor = interface.ifa_next

            let flags = interface.ifa_flags
            guard (flags & UInt32(IFF_UP)) != 0,
                  (flags & UInt32(IFF_LOOPBACK)) == 0,
                  let address = interface.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_LINK),
                  let data = interface.ifa_data
            else {
                continue
            }

            let name = String(cString: interface.ifa_name)
            guard isPhysicalInterface(name) else { continue }

            let counters = data.assumingMemoryBound(to: if_data.self).pointee
            let existing = result[name] ?? InterfaceCounters(received: 0, sent: 0)
            result[name] = InterfaceCounters(
                received: existing.received + UInt64(counters.ifi_ibytes),
                sent: existing.sent + UInt64(counters.ifi_obytes)
            )
        }

        return result
    }

    /// Counters exposed by `NET_RT_IFLIST2` are nominally 64-bit, but some
    /// macOS network drivers only keep the low 32 bits. Detect the wrap near
    /// 4 GiB and carry the remainder across; a reset at a low value is still
    /// treated as zero traffic.
    private static let wrapThreshold: UInt64 = 0xF000_0000
    private static let resetCeiling: UInt64 = 0x1000_0000
    private static let counterSpace: UInt64 = 1 << 32

    private static func delta(current: UInt64, previous: UInt64) -> UInt64 {
        if current >= previous {
            return current - previous
        }
        if previous >= wrapThreshold, current < resetCeiling {
            return counterSpace - previous + current
        }
        return 0
    }

    /// Sums only the delta of interfaces present in both snapshots. A newly
    /// plugged-in adapter starts at its own lifetime total, which must not be
    /// counted as traffic for this sample.
    public static func deltas(
        from previous: [String: InterfaceCounters],
        to current: [String: InterfaceCounters]
    ) -> (received: UInt64, sent: UInt64) {
        var received: UInt64 = 0
        var sent: UInt64 = 0

        for (name, currentCounters) in current {
            guard let previousCounters = previous[name] else { continue }

            let receivedDelta = delta(current: currentCounters.received, previous: previousCounters.received)
            let sentDelta = delta(current: currentCounters.sent, previous: previousCounters.sent)

            let (newReceived, receivedOverflow) = received.addingReportingOverflow(receivedDelta)
            let (newSent, sentOverflow) = sent.addingReportingOverflow(sentDelta)
            received = receivedOverflow ? UInt64.max : newReceived
            sent = sentOverflow ? UInt64.max : newSent
        }

        return (received, sent)
    }
}
