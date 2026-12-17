import Foundation
import IOBluetooth

enum BluetoothDeviceKind {
    case speaker
    case keyboard

    var displayName: String {
        switch self {
        case .speaker:
            return "EDIFIER N300"
        case .keyboard:
            return "家里键盘"
        }
    }

    func matches(name: String) -> Bool {
        switch self {
        case .speaker:
            let upper = name.uppercased()
            return upper.contains("EDIFIER") && upper.contains("300")
        case .keyboard:
            return name == "家里键盘"
        }
    }
}

enum BluetoothControlError: LocalizedError {
    case poweredOff
    case noPairedDevices
    case deviceNotFound(String)
    case connectFailed(String, IOReturn)
    case pairCheckFailed

    var errorDescription: String? {
        switch self {
        case .poweredOff:
            return "蓝牙未开启"
        case .noPairedDevices:
            return "未找到已配对的蓝牙设备"
        case .deviceNotFound(let name):
            return "未找到「\(name)」"
        case .connectFailed(let name, let code):
            return "连接「\(name)」失败（\(code)）"
        case .pairCheckFailed:
            return "无法读取蓝牙设备"
        }
    }
}

enum BluetoothDisconnectOutcome {
    case disconnected
    case alreadyDisconnected
    case reconnected
    case notFound
}

struct BluetoothController {
    /// Public IOBluetooth only. Call this on a background queue: the first
    /// call can block while macOS shows the Bluetooth permission prompt.
    func pairedDevices() throws -> [IOBluetoothDevice] {
        if let host = IOBluetoothHostController.default(), host.powerState.rawValue != 1 {
            throw BluetoothControlError.poweredOff
        }
        guard let devices = IOBluetoothDevice.pairedDevices() else {
            throw BluetoothControlError.pairCheckFailed
        }
        let paired = devices.compactMap { $0 as? IOBluetoothDevice }
        guard !paired.isEmpty else {
            throw BluetoothControlError.noPairedDevices
        }
        return paired
    }

    /// Connects the best matching device and waits until it reports connected.
    @discardableResult
    func connect(_ kind: BluetoothDeviceKind, timeout: TimeInterval = 12) throws -> String {
        let devices = try pairedDevices()
        guard let device = bestMatch(kind, in: devices) else {
            throw BluetoothControlError.deviceNotFound(kind.displayName)
        }

        let name = device.name ?? kind.displayName
        if device.isConnected() {
            return name
        }

        let result = device.openConnection()
        // A timeout or "exclusive access" can still be followed by a successful
        // connection, so the device state is the source of truth.
        guard waitUntilConnected(device, timeout: timeout) else {
            throw BluetoothControlError.connectFailed(name, result)
        }
        return name
    }

    /// Best-effort disconnect. BLE HID devices are often reconnected by macOS
    /// right away, which is reported as `.reconnected`.
    func disconnect(_ kind: BluetoothDeviceKind) throws -> BluetoothDisconnectOutcome {
        let devices = try pairedDevices()
        guard let device = bestMatch(kind, in: devices) else {
            return .notFound
        }
        if !device.isConnected() {
            return .alreadyDisconnected
        }

        for _ in 0..<2 {
            _ = device.closeConnection()
            if waitUntilDisconnected(device, timeout: 2.5) {
                break
            }
        }

        if device.isConnected() {
            return .reconnected
        }

        // Give macOS a moment to auto-reconnect before declaring success.
        Thread.sleep(forTimeInterval: 1.0)
        return device.isConnected() ? .reconnected : .disconnected
    }

    private func bestMatch(
        _ kind: BluetoothDeviceKind,
        in devices: [IOBluetoothDevice]
    ) -> IOBluetoothDevice? {
        let matches = devices.filter { kind.matches(name: $0.name ?? "") }
        return matches.first(where: { $0.isConnected() }) ?? matches.first
    }

    private func waitUntilConnected(_ device: IOBluetoothDevice, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if device.isConnected() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return device.isConnected()
    }

    private func waitUntilDisconnected(_ device: IOBluetoothDevice, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if !device.isConnected() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return !device.isConnected()
    }
}
