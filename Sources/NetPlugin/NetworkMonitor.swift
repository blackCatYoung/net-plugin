import AppKit
import Combine
import Foundation
import NetPluginCore

@MainActor
final class NetworkMonitor: ObservableObject {
    @Published private(set) var downloadSpeed: Double = 0
    @Published private(set) var uploadSpeed: Double = 0
    @Published private(set) var samples: [SpeedSample] = []
    @Published private(set) var usage: DailyUsage
    @Published private(set) var cpuUsage: Double = 0
    @Published private(set) var cpuTemperature: Double?
    @Published private(set) var gpuUsage: Double?
    @Published private(set) var gpuTemperature: Double?
    @Published private(set) var cpuPower: Double?
    @Published private(set) var gpuPower: Double?
    @Published private(set) var socPower: Double?
    @Published private(set) var systemPower: Double?
    @Published private(set) var cpuSamples: [CPUSample] = []
    /// Wi-Fi SSID for the current sample, or a fallback such as "其他网络".
    @Published private(set) var currentNetworkName: String

    private let usageStore: UsageStore
    private let cpuHistoryStore: CPUHistoryStore
    private let speedHistoryStore: SpeedHistoryStore
    private let isDemo: Bool
    private var history = SpeedHistory(capacity: 900, window: 30 * 60)
    private var cpuHistory = CPUHistory(capacity: 900, window: 30 * 60)
    private var previousCounters: [String: InterfaceCounters]?
    private var previousCPUTicks: CPUTicks?
    private var previousSampleDate: Date?
    private var timer: DispatchSourceTimer?
    private var lastPersistedAt = Date()
    private var wakeObserver: NSObjectProtocol?

    init(isDemo: Bool = CommandLine.arguments.contains("--demo")) {
        self.isDemo = isDemo

        let supportDirectory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("NetPlugin", isDirectory: true)
        let usageURL = supportDirectory?.appendingPathComponent("usage.json")
        self.usageStore = UsageStore(fileURL: usageURL)
        self.cpuHistoryStore = CPUHistoryStore(
            fileURL: supportDirectory?.appendingPathComponent("cpu-history.json")
        )
        self.speedHistoryStore = SpeedHistoryStore(
            fileURL: supportDirectory?.appendingPathComponent("speed-history.json")
        )
        self.usage = usageStore.usage
        self.currentNetworkName = isDemo ? "Studio Wi-Fi" : WiFiNetworkReader.currentNetworkName()

        if !isDemo {
            // Show the previous session's last half hour right away instead of
            // starting from an empty chart. `replace` drops samples that fell
            // out of the thirty-minute window while the app was closed.
            history.replace(with: speedHistoryStore.load(), now: Date())
            samples = history.samples
            cpuHistory.replace(with: cpuHistoryStore.load(), now: Date())
            cpuSamples = cpuHistory.samples
        }

        if isDemo {
            seedDemoData()
        }
    }

    func start() {
        guard timer == nil else { return }

        if !isDemo {
            WiFiNetworkReader.requestLocationAuthorizationIfNeeded()
            refreshNetworkName()
            previousCounters = NetworkInterfaceReader.read()
            previousCPUTicks = CPUUsageReader.read()
            cpuTemperature = CPUTemperatureReader.readCelsius()
            gpuUsage = GPUUsageReader.read()
            gpuTemperature = GPUTemperatureReader.readCelsius()
            // Prime the cumulative energy counters so the first tick already
            // has a baseline to diff against.
            _ = SoCPowerReader.read()
            systemPower = SystemPowerReader.readWatts()
        }
        previousSampleDate = Date()

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(120))
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        timer.resume()
        self.timer = timer

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWake()
            }
        }
    }

    func stopAndSave() {
        timer?.cancel()
        timer = nil

        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }

        if !isDemo {
            usageStore.save()
            cpuHistoryStore.save(cpuHistory.samples)
            speedHistoryStore.save(history.samples)
        }
    }

    private func tick() {
        if isDemo {
            demoTick()
            return
        }

        let now = Date()
        refreshNetworkName()
        let current = NetworkInterfaceReader.read()

        guard let previous = previousCounters,
              let lastDate = previousSampleDate
        else {
            previousCounters = current
            previousSampleDate = now
            return
        }

        let elapsed = now.timeIntervalSince(lastDate)
        guard elapsed > 0.2 else { return }

        previousCounters = current
        previousSampleDate = now

        let delta = NetworkInterfaceReader.deltas(from: previous, to: current)

        // A gap this large means the process was asleep or suspended. The
        // interface counters still include that traffic, so keep it in the
        // daily total but do not report it as a two-second rate spike.
        if elapsed > 10 {
            recordUsage(delta, at: now)
            saveIfNeeded(at: now)
            downloadSpeed = 0
            uploadSpeed = 0
            resetCPU()
            return
        }

        let download = Double(delta.received) / elapsed
        let upload = Double(delta.sent) / elapsed

        apply(download: download, upload: upload, at: now)
        recordUsage(delta, at: now)
        saveIfNeeded(at: now)
        sampleCPU(at: now)
    }

    private func apply(download: Double, upload: Double, at date: Date) {
        downloadSpeed = download
        uploadSpeed = upload

        let sample = SpeedSample(date: date, download: download, upload: upload)
        history.append(sample, now: date)
        samples = history.samples
    }

    private func handleWake() {
        let now = Date()
        refreshNetworkName()
        let current = NetworkInterfaceReader.read()

        // Count traffic that happened while the machine was asleep, but discard
        // it as a rate sample for the same reason as the long-gap branch above.
        if let previous = previousCounters,
           let lastDate = previousSampleDate,
           now.timeIntervalSince(lastDate) > 10 {
            recordUsage(NetworkInterfaceReader.deltas(from: previous, to: current), at: now)
            usageStore.save()
            lastPersistedAt = now
        }

        previousCounters = current
        previousSampleDate = now
        downloadSpeed = 0
        uploadSpeed = 0
        resetCPU()

        if !isDemo {
            usageStore.rolloverIfNeeded(at: now)
            usage = usageStore.usage
        }
    }

    private func refreshNetworkName() {
        let name = WiFiNetworkReader.currentNetworkName()
        if name != currentNetworkName {
            currentNetworkName = name
        }
    }

    private func recordUsage(_ delta: (received: UInt64, sent: UInt64), at date: Date) {
        usageStore.add(
            downloaded: delta.received,
            uploaded: delta.sent,
            network: currentNetworkName,
            at: date
        )
        usage = usageStore.usage
    }

    private func saveIfNeeded(at date: Date) {
        guard date.timeIntervalSince(lastPersistedAt) >= 30 else { return }
        usageStore.save()
        // Keeping the chart history on disk means a crash or a forced quit
        // only loses the last half minute of chart data.
        cpuHistoryStore.save(cpuHistory.samples)
        speedHistoryStore.save(history.samples)
        lastPersistedAt = date
    }

    // MARK: - CPU

    private func sampleCPU(at date: Date) {
        let current = CPUUsageReader.read()
        var usage = 0.0
        if let previous = previousCPUTicks,
           let current,
           let measured = CPUUsageReader.usage(from: previous, to: current) {
            usage = measured
        }
        previousCPUTicks = current

        let temperature = CPUTemperatureReader.readCelsius()
        let gpu = GPUUsageReader.read()
        let gpuTemperature = GPUTemperatureReader.readCelsius()
        let soc = SoCPowerReader.read()
        let system = SystemPowerReader.readWatts()
        cpuUsage = usage
        cpuTemperature = temperature
        gpuUsage = gpu
        self.gpuTemperature = gpuTemperature
        cpuPower = soc?.cpu
        gpuPower = soc?.gpu
        socPower = soc?.package
        systemPower = system

        let sample = CPUSample(
            date: date,
            usage: usage,
            temperature: temperature,
            gpuUsage: gpu,
            gpuTemperature: gpuTemperature,
            cpuPower: soc?.cpu,
            gpuPower: soc?.gpu,
            socPower: soc?.package,
            systemPower: system
        )
        cpuHistory.append(sample, now: date)
        cpuSamples = cpuHistory.samples
    }

    private func resetCPU() {
        previousCPUTicks = CPUUsageReader.read()
        SoCPowerReader.reset()
        cpuUsage = 0
        cpuTemperature = CPUTemperatureReader.readCelsius()
        gpuUsage = GPUUsageReader.read()
        gpuTemperature = GPUTemperatureReader.readCelsius()
        cpuPower = nil
        gpuPower = nil
        socPower = nil
        systemPower = SystemPowerReader.readWatts()
    }

    // MARK: - Demo preview

    private func seedDemoData() {
        let now = Date()
        var seeded: [SpeedSample] = []
        seeded.reserveCapacity(900)

        var seededCPU: [CPUSample] = []
        seededCPU.reserveCapacity(900)

        for index in 0..<900 {
            let date = now.addingTimeInterval(Double(index - 899) * 2)
            let download = demoDownload(at: index)
            let upload = demoUpload(at: index)
            seeded.append(SpeedSample(date: date, download: download, upload: upload))
            seededCPU.append(
                CPUSample(
                    date: date,
                    usage: demoCPUUsage(at: index),
                    temperature: demoCPUTemperature(at: index),
                    gpuUsage: demoGPUUsage(at: index),
                    gpuTemperature: demoGPUTemperature(at: index),
                    cpuPower: demoCPUPower(at: index),
                    gpuPower: demoGPUPower(at: index),
                    socPower: demoSoCPower(at: index),
                    systemPower: demoSystemPower(at: index)
                )
            )
        }

        history.replace(with: seeded, now: now)
        cpuHistory.replace(with: seededCPU, now: now)
        samples = history.samples
        cpuSamples = cpuHistory.samples
        downloadSpeed = seeded.last?.download ?? 0
        uploadSpeed = seeded.last?.upload ?? 0
        cpuUsage = seededCPU.last?.usage ?? 0
        cpuTemperature = seededCPU.last?.temperature
        gpuUsage = seededCPU.last?.gpuUsage
        gpuTemperature = seededCPU.last?.gpuTemperature
        cpuPower = seededCPU.last?.cpuPower
        gpuPower = seededCPU.last?.gpuPower
        socPower = seededCPU.last?.socPower
        systemPower = seededCPU.last?.systemPower
        currentNetworkName = "Studio Wi-Fi"
        usage = DailyUsage(
            day: DailyUsage.dayKey(for: now),
            downloadedBytes: 8_642_000_000,
            uploadedBytes: 1_284_000_000,
            networks: [
                "Studio Wi-Fi": NetworkUsage(
                    downloadedBytes: 4_800_000_000,
                    uploadedBytes: 700_000_000
                ),
                "Home 5G": NetworkUsage(
                    downloadedBytes: 2_300_000_000,
                    uploadedBytes: 400_000_000
                ),
                "Coffee Shop": NetworkUsage(
                    downloadedBytes: 1_542_000_000,
                    uploadedBytes: 184_000_000
                )
            ]
        )
    }

    private func demoTick() {
        let now = Date()
        let index = Int(now.timeIntervalSince1970 / 2)
        let download = demoDownload(at: index)
        let upload = demoUpload(at: index)

        apply(download: download, upload: upload, at: now)
        let downloaded = UInt64(download * 2)
        let uploaded = UInt64(upload * 2)
        usage.downloadedBytes += downloaded
        usage.uploadedBytes += uploaded
        var networkUsage = usage.networks[currentNetworkName] ?? NetworkUsage()
        networkUsage.downloadedBytes += downloaded
        networkUsage.uploadedBytes += uploaded
        usage.networks[currentNetworkName] = networkUsage

        let cpuUsage = demoCPUUsage(at: index)
        let cpuTemperature = demoCPUTemperature(at: index)
        let gpuUsage = demoGPUUsage(at: index)
        let gpuTemperature = demoGPUTemperature(at: index)
        let cpuPower = demoCPUPower(at: index)
        let gpuPower = demoGPUPower(at: index)
        let socPower = demoSoCPower(at: index)
        let systemPower = demoSystemPower(at: index)
        self.cpuUsage = cpuUsage
        self.cpuTemperature = cpuTemperature
        self.gpuUsage = gpuUsage
        self.gpuTemperature = gpuTemperature
        self.cpuPower = cpuPower
        self.gpuPower = gpuPower
        self.socPower = socPower
        self.systemPower = systemPower
        cpuHistory.append(
            CPUSample(
                date: now,
                usage: cpuUsage,
                temperature: cpuTemperature,
                gpuUsage: gpuUsage,
                gpuTemperature: gpuTemperature,
                cpuPower: cpuPower,
                gpuPower: gpuPower,
                socPower: socPower,
                systemPower: systemPower
            ),
            now: now
        )
        cpuSamples = cpuHistory.samples
    }

    private func demoCPUPower(at index: Int) -> Double {
        let usage = demoCPUUsage(at: index)
        let i = Double(index)
        return max(1.8, 2.2 + usage * 0.26 + 0.8 * sin(i / 37 + 0.6))
    }

    private func demoGPUPower(at index: Int) -> Double {
        let usage = demoGPUUsage(at: index)
        let i = Double(index)
        return max(0.2, 0.25 + usage * 0.135 + 0.15 * sin(i / 29))
    }

    private func demoSoCPower(at index: Int) -> Double {
        demoCPUPower(at: index) + demoGPUPower(at: index) + 0.65 + 0.12 * sin(Double(index) / 19)
    }

    private func demoSystemPower(at index: Int) -> Double {
        let i = Double(index)
        return demoSoCPower(at: index) + 6.2 + 0.5 * sin(i / 43 + 1.9) + 0.25 * sin(i / 7)
    }

    private func demoCPUUsage(at index: Int) -> Double {
        let i = Double(index)
        var value = 17.0
        value += 8.0 * sin(i / 37)
        value += 4.5 * sin(i / 9 + 1.2)
        if index % 211 < 16 {
            value += 24 * sin(Double(index % 211) / 16 * .pi)
        }
        return min(96, max(3, value))
    }

    private func demoCPUTemperature(at index: Int) -> Double {
        let usage = demoCPUUsage(at: index)
        let i = Double(index)
        let baseline = 45.0 + 4.5 * sin(i / 53 + 0.4) + 2.0 * sin(i / 11)
        return min(94, baseline + usage * 0.34)
    }

    private func demoGPUTemperature(at index: Int) -> Double {
        let usage = demoGPUUsage(at: index)
        let i = Double(index)
        let baseline = 42.0 + 3.0 * sin(i / 61 + 0.9) + 1.5 * sin(i / 15 + 2.4)
        return min(92, baseline + usage * 0.30)
    }

    private func demoGPUUsage(at index: Int) -> Double {
        let i = Double(index)
        var value = 9.0
        value += 6.0 * sin(i / 47 + 0.7)
        value += 3.5 * sin(i / 17 + 2.1)
        if index % 173 < 22 {
            value += 54 * sin(Double(index % 173) / 22 * .pi)
        }
        return min(97, max(0, value))
    }

    private func demoDownload(at index: Int) -> Double {
        let i = Double(index)
        var value = 2_200_000.0
        value += 900_000 * sin(i / 41)
        value += 620_000 * sin(i / 13 + 0.8)
        value += 280_000 * sin(i / 5.5)

        if index % 233 < 14 {
            value += 4_200_000 * sin(Double(index % 233) / 14 * .pi)
        }
        return max(18_000, value)
    }

    private func demoUpload(at index: Int) -> Double {
        let i = Double(index)
        var value = 310_000.0
        value += 150_000 * sin(i / 29 + 1.7)
        value += 80_000 * sin(i / 9)
        return max(9_000, value)
    }
}
