import XCTest
@testable import NetPluginCore

final class TrafficFormatterTests: XCTestCase {
    func testRates() {
        XCTAssertEqual(TrafficFormatter.rate(0), "0 B/s")
        XCTAssertEqual(TrafficFormatter.rate(512), "512 B/s")
        XCTAssertEqual(TrafficFormatter.rate(1536), "1.5 KB/s")
        XCTAssertEqual(TrafficFormatter.rate(1_500_000), "1.4 MB/s")
        XCTAssertEqual(TrafficFormatter.rate(120_000_000), "114 MB/s")
    }

    func testTotals() {
        XCTAssertEqual(TrafficFormatter.bytes(UInt64(0)), "0 B")
        XCTAssertEqual(TrafficFormatter.bytes(UInt64(1024)), "1.00 KB")
        XCTAssertEqual(TrafficFormatter.bytes(UInt64(1_610_612_736)), "1.50 GB")
    }

    func testUnitPromotionWhenRoundingAtBoundary() {
        let almostOneMegabyte = 1023.96 * 1024
        XCTAssertEqual(TrafficFormatter.bytes(almostOneMegabyte), "1.00 MB")
    }

    func testTrafficValueParts() {
        let value = TrafficFormatter.rateValue(2_500_000)
        XCTAssertEqual(value.number, "2.4")
        XCTAssertEqual(value.unit, "MB/s")
        XCTAssertEqual(value.text, "2.4 MB/s")
        XCTAssertEqual(value.compactText, "2.4MB/s")
    }
}

final class SpeedHistoryTests: XCTestCase {
    func testPrunesSamplesOlderThanWindow() {
        let now = Date()
        var history = SpeedHistory(capacity: 10, window: 10)
        history.append(SpeedSample(date: now.addingTimeInterval(-20), download: 1, upload: 1), now: now)
        history.append(SpeedSample(date: now.addingTimeInterval(-5), download: 2, upload: 2), now: now)
        history.append(SpeedSample(date: now, download: 3, upload: 3), now: now)

        XCTAssertEqual(history.samples.count, 2)
        XCTAssertEqual(history.latest?.download, 3)
    }

    func testKeepsGPUTemperatureSeriesAndDefaultsToNil() {
        let now = Date()
        var history = CPUHistory(capacity: 10, window: 60)
        history.append(
            CPUSample(date: now.addingTimeInterval(-2), usage: 10, temperature: 40),
            now: now
        )
        history.append(
            CPUSample(
                date: now,
                usage: 30,
                temperature: 50,
                gpuUsage: 62,
                gpuTemperature: 44.6
            ),
            now: now
        )

        XCTAssertNil(history.samples.first?.gpuTemperature)
        XCTAssertEqual(history.samples.last?.gpuTemperature, 44.6)
    }

    func testPowerFieldsDefaultToNilAndSurviveHistory() {
        let now = Date()
        let legacy = CPUSample(date: now, usage: 10, temperature: 40)
        XCTAssertNil(legacy.cpuPower)
        XCTAssertNil(legacy.gpuPower)
        XCTAssertNil(legacy.socPower)
        XCTAssertNil(legacy.systemPower)

        var history = CPUHistory(capacity: 10, window: 60)
        history.append(
            CPUSample(
                date: now,
                usage: 30,
                temperature: 50,
                gpuUsage: 62,
                gpuTemperature: 44.6,
                cpuPower: 6.5,
                gpuPower: 1.2,
                socPower: 9.1,
                systemPower: 18.4
            ),
            now: now
        )

        XCTAssertEqual(history.latest?.cpuPower, 6.5)
        XCTAssertEqual(history.latest?.gpuPower, 1.2)
        XCTAssertEqual(history.latest?.socPower, 9.1)
        XCTAssertEqual(history.latest?.systemPower, 18.4)
    }

    func testRespectsCapacity() {
        let now = Date()
        var history = SpeedHistory(capacity: 3, window: 100)
        for index in 0..<6 {
            history.append(
                SpeedSample(
                    date: now.addingTimeInterval(Double(index)),
                    download: Double(index),
                    upload: 0
                ),
                now: now.addingTimeInterval(5)
            )
        }

        XCTAssertEqual(history.samples.count, 3)
        XCTAssertEqual(history.samples.map(\.download), [3, 4, 5])
    }

    func testOutOfOrderSamplesAreIgnored() {
        let now = Date()
        var history = SpeedHistory()
        history.append(SpeedSample(date: now, download: 10, upload: 0), now: now)
        history.append(SpeedSample(date: now.addingTimeInterval(-2), download: 99, upload: 0), now: now)
        XCTAssertEqual(history.samples.map(\.download), [10])
    }
}

final class DailyUsageTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour
        ))!
    }

    func testDayKeyUsesInjectedCalendar() {
        XCTAssertEqual(
            DailyUsage.dayKey(for: date(2026, 11, 12), calendar: calendar),
            "2026-11-12"
        )
    }

    func testRolloverResetsCounters() {
        let store = UsageStore(fileURL: nil, calendar: calendar, now: date(2026, 11, 12))
        store.add(downloaded: 100, uploaded: 25, network: "Home 5G", at: date(2026, 11, 12, 23))
        XCTAssertEqual(store.usage.downloadedBytes, 100)
        XCTAssertEqual(store.usage.uploadedBytes, 25)

        store.add(downloaded: 5, uploaded: 2, at: date(2026, 11, 13, 0))
        XCTAssertEqual(store.usage.day, "2026-11-13")
        XCTAssertEqual(store.usage.downloadedBytes, 5)
        XCTAssertEqual(store.usage.uploadedBytes, 2)
        XCTAssertTrue(store.usage.networks.isEmpty)
    }

    func testPersistenceRoundTrip() {
        let fileURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/usage-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let first = UsageStore(fileURL: fileURL, calendar: calendar, now: date(2026, 11, 12))
        first.add(downloaded: 4_096, uploaded: 1_024, at: date(2026, 11, 12))
        first.save()

        let second = UsageStore(fileURL: fileURL, calendar: calendar, now: date(2026, 11, 12, 18))
        XCTAssertEqual(second.usage.downloadedBytes, 4_096)
        XCTAssertEqual(second.usage.uploadedBytes, 1_024)
    }

    func testNetworkTotalsAreTrackedSeparately() {
        let store = UsageStore(fileURL: nil, calendar: calendar, now: date(2026, 11, 12))
        store.add(
            downloaded: 100,
            uploaded: 10,
            network: "Home 5G",
            at: date(2026, 11, 12)
        )
        store.add(
            downloaded: 250,
            uploaded: 25,
            network: "Home 5G",
            at: date(2026, 11, 12)
        )
        store.add(
            downloaded: 40,
            uploaded: 4,
            network: "Coffee Shop",
            at: date(2026, 11, 12)
        )

        XCTAssertEqual(store.usage.downloadedBytes, 390)
        XCTAssertEqual(store.usage.uploadedBytes, 39)
        XCTAssertEqual(store.usage.networks["Home 5G"]?.downloadedBytes, 350)
        XCTAssertEqual(store.usage.networks["Home 5G"]?.uploadedBytes, 35)
        XCTAssertEqual(store.usage.networks["Coffee Shop"]?.downloadedBytes, 40)
    }

    func testNetworkBreakdownSurvivesPersistence() {
        let fileURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/usage-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let first = UsageStore(fileURL: fileURL, calendar: calendar, now: date(2026, 11, 12))
        first.add(
            downloaded: 2_048,
            uploaded: 512,
            network: "Office Wi-Fi",
            at: date(2026, 11, 12)
        )
        first.save()

        let second = UsageStore(fileURL: fileURL, calendar: calendar, now: date(2026, 11, 12, 18))
        XCTAssertEqual(second.usage.networks["Office Wi-Fi"]?.downloadedBytes, 2_048)
        XCTAssertEqual(second.usage.networks["Office Wi-Fi"]?.uploadedBytes, 512)
    }

    func testLegacyUsageWithoutNetworksStillLoads() throws {
        let fileURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/usage-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let legacy = #"{"day":"2026-11-12","downloadedBytes":4096,"uploadedBytes":1024}"#
        try Data(legacy.utf8).write(to: fileURL)

        let store = UsageStore(fileURL: fileURL, calendar: calendar, now: date(2026, 11, 12))
        XCTAssertEqual(store.usage.downloadedBytes, 4_096)
        XCTAssertEqual(store.usage.uploadedBytes, 1_024)
        XCTAssertTrue(store.usage.networks.isEmpty)
    }

    func testStoreDiscardsPreviousDayFile() {
        let fileURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/usage-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let first = UsageStore(fileURL: fileURL, calendar: calendar, now: date(2026, 11, 12))
        first.add(downloaded: 1_000, uploaded: 200, at: date(2026, 11, 12))
        first.save()

        let second = UsageStore(fileURL: fileURL, calendar: calendar, now: date(2026, 11, 13))
        XCTAssertEqual(second.usage.day, "2026-11-13")
        XCTAssertEqual(second.usage.downloadedBytes, 0)
        XCTAssertEqual(second.usage.uploadedBytes, 0)
    }
}

final class NetworkInterfaceReaderTests: XCTestCase {
    func testOnlyPhysicalInterfacesAreIncluded() {
        XCTAssertTrue(NetworkInterfaceReader.isPhysicalInterface("en0"))
        XCTAssertTrue(NetworkInterfaceReader.isPhysicalInterface("en12"))
        XCTAssertTrue(NetworkInterfaceReader.isPhysicalInterface("pdp_ip0"))

        XCTAssertFalse(NetworkInterfaceReader.isPhysicalInterface("lo0"))
        XCTAssertFalse(NetworkInterfaceReader.isPhysicalInterface("utun3"))
        XCTAssertFalse(NetworkInterfaceReader.isPhysicalInterface("bridge0"))
        XCTAssertFalse(NetworkInterfaceReader.isPhysicalInterface("awdl0"))
    }

    func testDeltaSumsSharedInterfacesOnly() {
        let previous = [
            "en0": InterfaceCounters(received: 1_000, sent: 500),
            "en1": InterfaceCounters(received: 20, sent: 10)
        ]
        let current = [
            "en0": InterfaceCounters(received: 2_500, sent: 900),
            "en2": InterfaceCounters(received: 9_999, sent: 9_999)
        ]

        let delta = NetworkInterfaceReader.deltas(from: previous, to: current)
        XCTAssertEqual(delta.received, 1_500)
        XCTAssertEqual(delta.sent, 400)
    }

    func testCounterResetProducesZeroNotUnderflow() {
        let previous = ["en0": InterfaceCounters(received: 10_000, sent: 10_000)]
        let current = ["en0": InterfaceCounters(received: 10, sent: 20)]

        let delta = NetworkInterfaceReader.deltas(from: previous, to: current)
        XCTAssertEqual(delta.received, 0)
        XCTAssertEqual(delta.sent, 0)
    }

    func testThirtyTwoBitCounterWrapIsCounted() {
        let previous = ["en0": InterfaceCounters(
            received: UInt64(UInt32.max) - 9,
            sent: UInt64(UInt32.max) - 99
        )]
        let current = ["en0": InterfaceCounters(received: 20, sent: 200)]

        let delta = NetworkInterfaceReader.deltas(from: previous, to: current)
        XCTAssertEqual(delta.received, 30)
        XCTAssertEqual(delta.sent, 300)
    }
}

final class CPUHistoryTests: XCTestCase {
    func testPrunesSamplesOlderThanWindow() {
        let now = Date()
        var history = CPUHistory(capacity: 10, window: 10)
        history.append(
            CPUSample(date: now.addingTimeInterval(-20), usage: 10, temperature: 40),
            now: now
        )
        history.append(
            CPUSample(date: now.addingTimeInterval(-5), usage: 20, temperature: 45),
            now: now
        )
        history.append(
            CPUSample(date: now, usage: 30, temperature: 50),
            now: now
        )

        XCTAssertEqual(history.samples.count, 2)
        XCTAssertEqual(history.latest?.usage, 30)
    }

    func testKeepsGPUSeriesAndDefaultsToNil() {
        let now = Date()
        var history = CPUHistory(capacity: 10, window: 60)
        history.append(
            CPUSample(date: now.addingTimeInterval(-2), usage: 10, temperature: 40),
            now: now
        )
        history.append(
            CPUSample(date: now, usage: 30, temperature: 50, gpuUsage: 62),
            now: now
        )

        XCTAssertNil(history.samples.first?.gpuUsage)
        XCTAssertEqual(history.samples.last?.gpuUsage, 62)
    }

    func testRespectsCapacity() {
        let now = Date()
        var history = CPUHistory(capacity: 3, window: 100)
        for index in 0..<6 {
            history.append(
                CPUSample(
                    date: now.addingTimeInterval(Double(index)),
                    usage: Double(index),
                    temperature: nil
                ),
                now: now.addingTimeInterval(5)
            )
        }

        XCTAssertEqual(history.samples.count, 3)
        XCTAssertEqual(history.samples.map(\.usage), [3, 4, 5])
    }

    func testOutOfOrderSamplesAreIgnored() {
        let now = Date()
        var history = CPUHistory()
        history.append(CPUSample(date: now, usage: 10, temperature: nil), now: now)
        history.append(
            CPUSample(date: now.addingTimeInterval(-2), usage: 99, temperature: nil),
            now: now
        )
        XCTAssertEqual(history.samples.map(\.usage), [10])
    }
}

final class CPUUsageReaderTests: XCTestCase {
    func testUsageFromTickDeltas() {
        let previous = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        let current = CPUTicks(user: 150, system: 75, idle: 875, nice: 0)

        let usage = CPUUsageReader.usage(from: previous, to: current)
        XCTAssertEqual(usage ?? -1, 75, accuracy: 0.0001)
    }

    func testCounterResetReturnsNil() {
        let previous = CPUTicks(user: 1_000, system: 500, idle: 8_000, nice: 0)
        let current = CPUTicks(user: 10, system: 5, idle: 80, nice: 0)

        XCTAssertNil(CPUUsageReader.usage(from: previous, to: current))
    }

    func testNoElapsedTicksReturnsNil() {
        let ticks = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        XCTAssertNil(CPUUsageReader.usage(from: ticks, to: ticks))
    }
}

final class GPUUsageReaderTests: XCTestCase {
    func testReadsDeviceUtilization() {
        let statistics: [String: Any] = [
            "Device Utilization %": NSNumber(value: 37),
            "Renderer Utilization %": NSNumber(value: 12)
        ]
        XCTAssertEqual(GPUUsageReader.utilization(from: statistics), 37)
    }

    func testFallsBackToRendererUtilization() {
        let statistics: [String: Any] = ["Renderer Utilization %": NSNumber(value: 52.5)]
        XCTAssertEqual(GPUUsageReader.utilization(from: statistics), 52.5)
    }

    func testAcceptsStringPercentages() {
        let statistics: [String: Any] = ["Device Utilization %": " 63% "]
        XCTAssertEqual(GPUUsageReader.utilization(from: statistics), 63)
    }

    func testClampsOutOfRangeValues() {
        XCTAssertEqual(GPUUsageReader.utilization(from: ["Device Utilization %": 140]), 100)
        XCTAssertEqual(GPUUsageReader.utilization(from: ["Device Utilization %": -8]), 0)
    }

    func testMissingKeysReturnNil() {
        let statistics: [String: Any] = ["TiledSceneBytes": NSNumber(value: 557_056)]
        XCTAssertNil(GPUUsageReader.utilization(from: statistics))
        XCTAssertNil(GPUUsageReader.utilization(from: ["Device Utilization %": "n/a"]))
    }

    func testLiveReadIsInRange() {
        guard let usage = GPUUsageReader.read() else {
            // Machines without a readable IOAccelerator simply hide the series.
            return
        }
        XCTAssertTrue((0...100).contains(usage), "unexpected GPU utilization \(usage)")
        print("live GPU utilization: \(usage)%")
    }
}

final class ChartSmootherTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testResamplesToUniformGrid() {
        let points = (0..<600).map { index in
            (now.addingTimeInterval(-Double(index) * 2), Double?.some(4))
        }
        let result = ChartSmoother.smooth(
            points,
            step: 10,
            sigma: 10,
            window: 1200,
            now: now
        )

        XCTAssertEqual(result.count, 121)
        XCTAssertEqual(result.first?.date, now.addingTimeInterval(-1200))
        XCTAssertEqual(result.last?.date, now)
        XCTAssertEqual(result[60].value ?? -1, 4, accuracy: 0.001)
    }

    func testLeavesGapWhereSamplesStop() {
        let points = (0..<30).map { index in
            (now.addingTimeInterval(-Double(index) * 2), Double?.some(7))
        }
        let result = ChartSmoother.smooth(
            points,
            step: 10,
            sigma: 10,
            window: 600,
            now: now
        )

        XCTAssertEqual(result.last?.value ?? -1, 7, accuracy: 0.001)
        XCTAssertNil(result.first?.value)
    }

    func testSoftensShortSpikeButKeepsItVisible() {
        var points: [(Date, Double?)] = []
        for index in 0..<300 {
            let date = now.addingTimeInterval(-Double(index) * 2)
            points.append((date, index == 150 ? 20 : 1))
        }
        let result = ChartSmoother.smooth(
            points,
            step: 10,
            sigma: 10,
            window: 600,
            now: now
        )

        let peak = result.compactMap(\.value).max() ?? 0
        XCTAssertGreaterThan(peak, 1)
        XCTAssertLessThan(peak, 20)
    }

    func testIgnoresNilValues() {
        let points = (0..<100).map { index in
            (now.addingTimeInterval(-Double(index) * 2), Double?.none)
        }
        let result = ChartSmoother.smooth(
            points,
            step: 10,
            sigma: 10,
            window: 600,
            now: now
        )

        XCTAssertTrue(result.allSatisfy { $0.value == nil })
    }
}

final class CPUHistoryStoreTests: XCTestCase {
    private func tempURL() -> URL {
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/cpu-history-test-\(UUID().uuidString).json")
    }

    func testRoundTripPreservesSamples() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let samples = [
            CPUSample(
                date: now,
                usage: 12,
                temperature: 40,
                gpuUsage: 3,
                gpuTemperature: 41,
                cpuPower: 2.5,
                gpuPower: 0.3,
                socPower: 3.4,
                systemPower: 9.8
            ),
            CPUSample(date: now.addingTimeInterval(2), usage: 7, temperature: nil)
        ]

        CPUHistoryStore(fileURL: url).save(samples)
        let loaded = CPUHistoryStore(fileURL: url).load()

        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded[0], samples[0])
        XCTAssertEqual(loaded[1], samples[1])
    }

    func testSpeedHistoryStoreRoundTrip() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let samples = [
            SpeedSample(date: now, download: 1_500_000, upload: 90_000),
            SpeedSample(date: now.addingTimeInterval(2), download: 0, upload: 0)
        ]

        SpeedHistoryStore(fileURL: url).save(samples)

        XCTAssertEqual(SpeedHistoryStore(fileURL: url).load(), samples)
    }

    func testCorruptFileLoadsAsEmpty() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)
        XCTAssertTrue(CPUHistoryStore(fileURL: url).load().isEmpty)
    }

    func testMissingOptionalKeysDecodeAsNil() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let objects: [[String: Any]] = [
            ["date": date.timeIntervalSinceReferenceDate, "usage": 12.5]
        ]
        try JSONSerialization.data(withJSONObject: objects).write(to: url)

        let loaded = CPUHistoryStore(fileURL: url).load()

        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.usage, 12.5)
        XCTAssertNil(loaded.first?.temperature)
        XCTAssertNil(loaded.first?.cpuPower)
    }

    func testLoadedHistoryDropsSamplesOutsideWindow() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let samples = [
            CPUSample(date: now.addingTimeInterval(-3600), usage: 10, temperature: nil),
            CPUSample(date: now.addingTimeInterval(-60), usage: 20, temperature: nil)
        ]

        var history = CPUHistory(capacity: 900, window: 1800)
        history.replace(with: samples, now: now)

        XCTAssertEqual(history.samples.map(\.usage), [20])
    }
}
