import Foundation
import ServiceManagement

@MainActor
final class LaunchAtLoginManager: ObservableObject {
    @Published private(set) var isEnabled: Bool = false
    @Published private(set) var requiresApproval: Bool = false
    @Published private(set) var message: String?

    private let agentLabel = "com.darckat.NetPlugin.LoginAgent"
    private let preferencesKey = "didConfigureLaunchAtLogin"

    init() {
        refresh()
    }

    /// Called once after the first normal launch. The app is meant to live in
    /// the menu bar, so it enables itself at login unless the user turns it off.
    func enableOnFirstLaunchIfNeeded(isDemo: Bool) {
        guard !isDemo else { return }

        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: preferencesKey) else { return }
        defaults.set(true, forKey: preferencesKey)

        if !isEnabled {
            setEnabled(true)
        }
    }

    func setEnabled(_ enabled: Bool) {
        message = nil

        if enabled {
            enable()
        } else {
            disable()
        }

        refresh()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func enable() {
        do {
            try SMAppService.mainApp.register()

            switch SMAppService.mainApp.status {
            case .enabled:
                removeAgent()
                message = nil
            case .requiresApproval:
                removeAgent()
                requiresApproval = true
                message = "请在“系统设置 › 通用 › 登录项”中允许 NetPlugin。"
            default:
                // Registration reported success but did not take effect; the
                // compatibility agent below still guarantees login startup.
                guard installAgent() else {
                    message = "无法启用开机启动，请重试。"
                    return
                }
            }
        } catch {
            // Ad-hoc signed / development builds are sometimes rejected by
            // SMAppService. A per-user LaunchAgent is a reliable fallback.
            guard installAgent() else {
                message = "无法启用开机启动：\(error.localizedDescription)"
                return
            }
        }
    }

    private func disable() {
        do {
            try SMAppService.mainApp.unregister()
        } catch {
            // Not registered is fine; remove the fallback as well.
        }
        removeAgent()
        requiresApproval = false
    }

    private func refresh() {
        let status = SMAppService.mainApp.status
        let hasAgent = FileManager.default.fileExists(atPath: agentURL.path)

        requiresApproval = status == .requiresApproval && !hasAgent
        isEnabled = status == .enabled || status == .requiresApproval || hasAgent

        if requiresApproval {
            message = "请在“系统设置 › 通用 › 登录项”中允许 NetPlugin。"
        } else if hasAgent, isEnabled {
            message = nil
        }
    }

    // MARK: - LaunchAgent compatibility

    private var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(agentLabel).plist")
    }

    @discardableResult
    private func installAgent() -> Bool {
        guard let executable = Bundle.main.executablePath else { return false }

        let plist: [String: Any] = [
            "Label": agentLabel,
            "ProgramArguments": [executable],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive"
        ]

        do {
            try FileManager.default.createDirectory(
                at: agentURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try PropertyListSerialization.data(
                fromPropertyList: plist,
                format: .xml,
                options: 0
            )
            try data.write(to: agentURL, options: .atomic)
            return true
        } catch {
            message = "无法写入登录项：\(error.localizedDescription)"
            return false
        }
    }

    private func removeAgent() {
        try? FileManager.default.removeItem(at: agentURL)
    }
}
