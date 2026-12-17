import AppKit
import NetPluginCore
import SwiftUI

enum PopoverMetrics {
    static let width: CGFloat = 348
    static let height: CGFloat = 832
}

struct PopoverView: View {
    @ObservedObject var monitor: NetworkMonitor
    @ObservedObject var loginManager: LaunchAtLoginManager
    @ObservedObject var homeMode: HomeModeManager

    @State private var showingBreakdown: Bool

    init(
        monitor: NetworkMonitor,
        loginManager: LaunchAtLoginManager,
        homeMode: HomeModeManager,
        startsWithBreakdown: Bool = false
    ) {
        self.monitor = monitor
        self.loginManager = loginManager
        self.homeMode = homeMode
        _showingBreakdown = State(initialValue: startsWithBreakdown)
    }

    private var accentColor: Color {
        Color(nsColor: .controlAccentColor)
    }

    private var accentForeground: Color {
        let color = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        let luminance = 0.2126 * color.redComponent
            + 0.7152 * color.greenComponent
            + 0.0722 * color.blueComponent
        return luminance > 0.62 ? Color.black.opacity(0.85) : Color.white
    }

    private let downloadColor = Color(red: 0.16, green: 0.50, blue: 1.0)
    private let uploadColor = Color(red: 0.08, green: 0.70, blue: 0.48)
    private let cpuUsageColor = Color(red: 0.52, green: 0.35, blue: 0.96)
    private let cpuTemperatureColor = Color(red: 0.95, green: 0.51, blue: 0.20)
    private let gpuUsageColor = CPUChartView.gpuColor
    private let gpuTemperatureColor = CPUChartView.gpuColor
    private let cpuPowerColor = CPUMetric.power.color
    private let gpuPowerColor = CPUMetric.power.secondaryColor
    private let socPowerColor = CPUMetric.systemPower.color
    private let systemPowerColor = CPUMetric.systemPower.secondaryColor

    var body: some View {
        ZStack {
            if showingBreakdown {
                breakdownView
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                mainContent
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
        .clipped()
        .animation(.easeInOut(duration: 0.22), value: showingBreakdown)
    }

    private var mainContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            totals
            cpuSection
            chartSection

            Spacer(minLength: 0)

            homeModeSection
            footer
        }
        .padding(16)
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    private var breakdownView: some View {
        NetworkBreakdownView(
            usage: monitor.usage,
            currentNetworkName: monitor.currentNetworkName,
            downloadColor: downloadColor,
            uploadColor: uploadColor,
            onBack: {
                withAnimation(.easeInOut(duration: 0.22)) {
                    showingBreakdown = false
                }
            }
        )
    }

    private func openBreakdown() {
        withAnimation(.easeInOut(duration: 0.22)) {
            showingBreakdown = true
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.22, green: 0.55, blue: 1.0),
                                Color(red: 0.34, green: 0.28, blue: 0.93)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "network")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)
            .shadow(color: downloadColor.opacity(0.25), radius: 5, y: 2)

            VStack(alignment: .leading, spacing: 2) {
                Text("网络与 CPU")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text("每 2 秒刷新")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 5, height: 5)
                Text("实时")
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(Color.green)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.green.opacity(0.12)))
        }
    }

    private var totals: some View {
        HStack(spacing: 10) {
            Button(action: openBreakdown) {
                StatCard(
                    title: "今日下载",
                    value: TrafficFormatter.bytesValue(monitor.usage.downloadedBytes),
                    icon: "arrow.down",
                    color: downloadColor,
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .accessibilityLabel("查看今日下载和上传的网络明细")

            Button(action: openBreakdown) {
                StatCard(
                    title: "今日上传",
                    value: TrafficFormatter.bytesValue(monitor.usage.uploadedBytes),
                    icon: "arrow.up",
                    color: uploadColor,
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .accessibilityLabel("查看今日下载和上传的网络明细")
        }
    }

    private var cpuSection: some View {
        VStack(spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("CPU / GPU")
                        .font(.system(size: 12, weight: .semibold))
                    Text("过去 30 分钟")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                // Utilization and its temperature stay paired, so the same
                // colours read left (CPU) to right (GPU) as in the charts.
                HStack(alignment: .firstTextBaseline, spacing: 11) {
                    cpuMetric(
                        title: "CPU",
                        value: String(format: "%.0f%%", monitor.cpuUsage),
                        color: cpuUsageColor
                    )
                    cpuMetric(
                        title: "CPU 温度",
                        value: formattedCPUTemperature,
                        color: cpuTemperatureColor
                    )
                    cpuMetric(
                        title: "GPU",
                        value: formattedGPU,
                        color: gpuUsageColor
                    )
                    cpuMetric(
                        title: "GPU 温度",
                        value: formattedGPUTemperature,
                        color: gpuTemperatureColor
                    )
                }
            }

            HStack(spacing: 11) {
                Spacer(minLength: 0)
                cpuMetric(
                    title: "CPU 功耗",
                    value: formattedPower(monitor.cpuPower),
                    color: cpuPowerColor
                )
                cpuMetric(
                    title: "GPU 功耗",
                    value: formattedPower(monitor.gpuPower),
                    color: gpuPowerColor
                )
                cpuMetric(
                    title: "SoC",
                    value: formattedPower(monitor.socPower),
                    color: socPowerColor
                )
                cpuMetric(
                    title: "整机",
                    value: formattedPower(monitor.systemPower),
                    color: systemPowerColor
                )
            }

            HStack(spacing: 8) {
                CPUChartView(samples: monitor.cpuSamples, metric: .usage)
                    .frame(height: 104)
                CPUChartView(samples: monitor.cpuSamples, metric: .temperature)
                    .frame(height: 104)
            }

            HStack(spacing: 8) {
                CPUChartView(samples: monitor.cpuSamples, metric: .power)
                    .frame(height: 104)
                CPUChartView(samples: monitor.cpuSamples, metric: .systemPower)
                    .frame(height: 104)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(0.042))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.055), lineWidth: 0.5)
        )
    }

    private var formattedGPU: String {
        guard let gpu = monitor.gpuUsage else { return "--" }
        return String(format: "%.0f%%", gpu)
    }

    private var formattedCPUTemperature: String {
        guard let temperature = monitor.cpuTemperature else { return "--" }
        return String(format: "%.1f°C", temperature)
    }

    private var formattedGPUTemperature: String {
        guard let temperature = monitor.gpuTemperature else { return "--" }
        return String(format: "%.1f°C", temperature)
    }

    private func formattedPower(_ watts: Double?) -> String {
        guard let watts else { return "-" }
        return String(format: "%.1fW", watts)
    }

    private func cpuMetric(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            HStack(spacing: 3) {
                Circle()
                    .fill(color)
                    .frame(width: 4, height: 4)
                Text(title)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var chartSection: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("速率趋势")
                        .font(.system(size: 12, weight: .semibold))
                    Text("过去 30 分钟")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                HStack(spacing: 9) {
                    LegendItem(
                        symbol: "↓",
                        value: TrafficFormatter.rateValue(monitor.downloadSpeed),
                        color: downloadColor
                    )
                    LegendItem(
                        symbol: "↑",
                        value: TrafficFormatter.rateValue(monitor.uploadSpeed),
                        color: uploadColor
                    )
                }
            }

            SpeedChartView(samples: monitor.samples)
                .frame(height: 150)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(0.042))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.055), lineWidth: 0.5)
        )
    }

    private var homeModeSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                homeMode.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "house.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 16, alignment: .center)

                    Text("回家模式")
                        .font(.system(size: 12, weight: .semibold))

                    Spacer(minLength: 6)

                    if homeMode.isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                            .tint(homeMode.isEnabled ? accentForeground : accentColor)
                    } else {
                        Text(homeMode.isEnabled ? "已开启" : "已关闭")
                            .font(.system(size: 9.5, weight: .medium))
                            .opacity(0.85)
                    }
                }
                .foregroundStyle(homeMode.isEnabled ? accentForeground : Color.primary)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            homeMode.isEnabled
                                ? accentColor
                                : Color.primary.opacity(0.055)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            homeMode.isEnabled
                                ? Color.white.opacity(0.16)
                                : Color.primary.opacity(0.07),
                            lineWidth: 0.5
                        )
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(homeMode.isBusy)
            .accessibilityLabel("回家模式")
            .accessibilityValue(homeMode.isEnabled ? "已开启" : "已关闭")
            .help("连接音响和键盘，并把外接显示器设为主屏")

            if let message = homeMode.statusMessage {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: homeMode.statusIsError
                          ? "exclamationmark.triangle.fill"
                          : "info.circle")
                        .font(.system(size: 8.5))
                        .foregroundStyle(homeMode.statusIsError ? Color.orange : Color.secondary)

                    Text(message)
                        .font(.system(size: 8.5))
                        .foregroundStyle(homeMode.statusIsError
                                         ? Color.orange.opacity(0.9)
                                         : Color.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 2)

                    if homeMode.needsBluetoothPermission {
                        Button("去允许") {
                            homeMode.openBluetoothSettings()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(accentColor)
                    }
                }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 7) {
            Divider()
                .opacity(0.55)

            HStack {
                HStack(spacing: 6) {
                    MiniSwitch(
                        isOn: Binding(
                            get: { loginManager.isEnabled },
                            set: { loginManager.setEnabled($0) }
                        ),
                        color: downloadColor
                    )
                    Text("开机自动启动")
                        .font(.system(size: 10.5))
                }

                Spacer()

                Button {
                    NSApp.terminate(nil)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "power")
                            .font(.system(size: 9, weight: .semibold))
                        Text("退出")
                            .font(.system(size: 10.5))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("q", modifiers: .command)
                .help("退出 NetPlugin")
            }

            if let message = loginManager.message {
                HStack(spacing: 4) {
                    Image(systemName: loginManager.requiresApproval
                          ? "exclamationmark.triangle.fill"
                          : "info.circle")
                        .font(.system(size: 8.5))
                        .foregroundStyle(loginManager.requiresApproval ? Color.orange : Color.secondary)

                    Text(message)
                        .font(.system(size: 8.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)

                    Spacer(minLength: 2)

                    if loginManager.requiresApproval {
                        Button("去允许") {
                            loginManager.openLoginItemsSettings()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(downloadColor)
                    }
                }
            }
        }
    }
}

private struct StatCard: View {
    let title: String
    let value: TrafficValue
    let icon: String
    let color: Color
    var showsChevron: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 8.5, weight: .bold))
                Text(title)
                    .font(.system(size: 10, weight: .medium))

                Spacer(minLength: 2)

                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7.5, weight: .semibold))
                        .foregroundStyle(color.opacity(0.65))
                }
            }
            .foregroundStyle(color)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.number)
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(value.unit)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(color.opacity(0.065))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(color.opacity(0.12), lineWidth: 0.5)
        )
    }
}

private struct LegendItem: View {
    let symbol: String
    let value: TrafficValue
    let color: Color

    var body: some View {
        Text("\(symbol) \(value.compactText)")
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

/// A compact switch drawn with shapes so it stays crisp at this size and
/// renders identically in the popover and in offscreen previews.
private struct MiniSwitch: View {
    @Binding var isOn: Bool
    let color: Color

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(isOn ? color : Color.primary.opacity(0.16))

                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
                    .padding(2)
            }
            .frame(width: 28, height: 16)
            .animation(.easeInOut(duration: 0.15), value: isOn)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("开机自动启动")
        .accessibilityValue(isOn ? "已开启" : "已关闭")
    }
}
