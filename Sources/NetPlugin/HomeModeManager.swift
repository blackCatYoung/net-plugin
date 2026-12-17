import AppKit
import Combine
import CoreGraphics
import Foundation
import NetPluginCore

@MainActor
final class HomeModeManager: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var isBusy = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var statusIsError = false
    @Published private(set) var needsBluetoothPermission = false

    private static let enabledKey = "HomeMode.enabled"

    private let isDemo: Bool
    private let defaults: UserDefaults
    private let layoutStore: DisplayLayoutStore
    private let bluetooth = BluetoothController()
    private let displayController = DisplayController()
    private let bluetoothQueue = DispatchQueue(
        label: "com.darckat.NetPlugin.home-mode",
        qos: .userInitiated
    )
    private var operation: Task<Void, Never>?

    init(
        isDemo: Bool = false,
        defaults: UserDefaults = .standard,
        previewEnabled: Bool = false,
        reapplyOnLaunch: Bool = true
    ) {
        self.isDemo = isDemo
        self.defaults = defaults
        self.layoutStore = DisplayLayoutStore(defaults: defaults)

        let storedEnabled = !isDemo && defaults.bool(forKey: Self.enabledKey)
        self.isEnabled = previewEnabled || storedEnabled

        if previewEnabled {
            statusMessage = "已连接音响与键盘，外接显示器为主屏"
        } else if storedEnabled {
            statusMessage = "正在恢复回家模式…"
        } else {
            statusMessage = "连接音响、键盘，并把外接显示器设为主屏"
        }

        if storedEnabled && reapplyOnLaunch {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                self?.reapply()
            }
        }
    }

    func toggle() {
        guard !isBusy else { return }
        setEnabled(!isEnabled)
    }

    func setEnabled(_ enabled: Bool) {
        guard !isBusy, enabled != isEnabled else { return }

        guard !isDemo else {
            isEnabled = enabled
            statusIsError = false
            statusMessage = enabled
                ? "已连接音响与键盘，外接显示器为主屏"
                : "已关闭回家模式"
            return
        }

        isBusy = true
        statusIsError = false
        needsBluetoothPermission = false
        statusMessage = enabled
            ? "正在连接蓝牙设备…"
            : "正在断开蓝牙并恢复显示器…"

        operation = Task { [weak self] in
            guard let self else { return }
            if enabled {
                await self.performEnable()
            } else {
                await self.performDisable()
            }
        }
    }

    func openBluetoothSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
        ) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Enable

    private func reapply() {
        guard !isBusy else { return }
        isBusy = true
        statusIsError = false
        needsBluetoothPermission = false
        statusMessage = "正在恢复回家模式…"
        operation = Task { [weak self] in
            await self?.performEnable()
        }
    }

    private func performEnable() async {
        defer {
            isBusy = false
            operation = nil
        }

        var warnings: [String] = []
        var completedSteps = 0

        statusMessage = "正在连接 EDIFIER N300…"
        do {
            let name = try await runBluetooth { try $0.connect(.speaker) }
            completedSteps += 1
            statusMessage = "已连接 \(name)，正在连接家里键盘…"
        } catch {
            warnings.append(error.localizedDescription)
            noteBluetoothAccessError(error)
        }

        statusMessage = "正在连接家里键盘…"
        do {
            let name = try await runBluetooth { try $0.connect(.keyboard) }
            completedSteps += 1
            statusMessage = "已连接 \(name)，正在切换主显示器…"
        } catch {
            warnings.append(error.localizedDescription)
            noteBluetoothAccessError(error)
        }

        statusMessage = "正在切换主显示器…"
        do {
            if try enableExternalDisplay() {
                completedSteps += 1
            }
        } catch {
            warnings.append(error.localizedDescription)
        }

        guard completedSteps > 0 else {
            isEnabled = false
            if !isDemo { defaults.set(false, forKey: Self.enabledKey) }
            statusIsError = true
            statusMessage = warnings.joined(separator: "；")
            return
        }

        isEnabled = true
        if !isDemo { defaults.set(true, forKey: Self.enabledKey) }
        statusIsError = !warnings.isEmpty
        if warnings.isEmpty {
            statusMessage = "已连接音响与键盘，外接显示器为主屏"
        } else {
            statusMessage = "已开启；" + warnings.joined(separator: "；")
        }
    }

    @discardableResult
    private func enableExternalDisplay() throws -> Bool {
        let displays = displayController.activeDisplays()
        guard let external = displayController.externalDisplay(among: displays) else {
            throw DisplayControlError.noExternalDisplay
        }
        if external.isMain {
            return false
        }

        let hadSnapshot = layoutStore.load() != nil
        if !hadSnapshot {
            layoutStore.save(DisplayArrangement.snapshot(from: displays))
        }

        let origins = DisplayArrangement.originsPlacingMain(external.id, among: displays)
        do {
            try displayController.apply(origins: origins)
        } catch {
            if !hadSnapshot { layoutStore.clear() }
            throw error
        }

        let after = displayController.activeDisplays()
        guard after.first(where: { $0.id == external.id })?.isMain == true else {
            if !hadSnapshot { layoutStore.clear() }
            throw DisplayControlError.mainDisplayDidNotChange
        }
        return true
    }

    // MARK: - Disable

    private func performDisable() async {
        defer {
            isBusy = false
            operation = nil
        }

        var warnings: [String] = []

        statusMessage = "正在断开蓝牙设备…"
        for (kind, label) in [(BluetoothDeviceKind.speaker, "音响"), (.keyboard, "键盘")] {
            do {
                let outcome = try await runBluetooth { try $0.disconnect(kind) }
                switch outcome {
                case .reconnected:
                    warnings.append("\(label)被系统自动重连，未能保持断开")
                case .disconnected, .alreadyDisconnected, .notFound:
                    break
                }
            } catch {
                warnings.append("\(label)断开失败：\(error.localizedDescription)")
                noteBluetoothAccessError(error)
            }
        }

        statusMessage = "正在恢复显示器设置…"
        do {
            try restoreDisplayArrangement()
        } catch {
            warnings.append("显示器恢复失败：\(error.localizedDescription)")
        }

        isEnabled = false
        if !isDemo { defaults.set(false, forKey: Self.enabledKey) }
        statusIsError = !warnings.isEmpty
        if warnings.isEmpty {
            statusMessage = "已关闭回家模式"
        } else {
            statusMessage = "已关闭；" + warnings.joined(separator: "；")
        }
    }

    private func restoreDisplayArrangement() throws {
        guard let snapshot = layoutStore.load() else { return }

        let displays = displayController.activeDisplays()
        guard !displays.isEmpty else {
            layoutStore.clear()
            return
        }

        let fallbackMainID = displays.first(where: \.isBuiltin)?.id ?? displays[0].id
        guard let plan = DisplayArrangement.restorePlan(
            snapshot: snapshot,
            displays: displays,
            fallbackMainID: fallbackMainID
        ) else {
            layoutStore.clear()
            return
        }

        try displayController.apply(origins: plan)
        layoutStore.clear()
    }

    // MARK: - Helpers

    private func runBluetooth<T>(
        _ work: @escaping (BluetoothController) throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let controller = bluetooth
            bluetoothQueue.async {
                do {
                    continuation.resume(returning: try work(controller))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func noteBluetoothAccessError(_ error: Error) {
        guard let bluetoothError = error as? BluetoothControlError else { return }
        switch bluetoothError {
        case .noPairedDevices, .pairCheckFailed:
            needsBluetoothPermission = true
        case .poweredOff, .deviceNotFound, .connectFailed:
            break
        }
    }
}

private struct DisplayLayoutStore {
    private static let key = "HomeMode.displaySnapshot.v1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func load() -> DisplayArrangementSnapshot? {
        guard let data = defaults.data(forKey: Self.key) else { return nil }
        return try? JSONDecoder().decode(DisplayArrangementSnapshot.self, from: data)
    }

    func save(_ snapshot: DisplayArrangementSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: Self.key)
    }

    func clear() {
        defaults.removeObject(forKey: Self.key)
    }
}
