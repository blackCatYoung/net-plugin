import NetPluginCore
import SwiftUI

/// Inner page reached by tapping either of the two daily-total cards.
/// Shows the per-network split for both download and upload.
struct NetworkBreakdownView: View {
    let usage: DailyUsage
    let currentNetworkName: String
    let downloadColor: Color
    let uploadColor: Color
    let onBack: () -> Void

    private struct Row: Identifiable {
        let name: String
        let downloaded: UInt64
        let uploaded: UInt64
        let isCurrent: Bool
        let isFallback: Bool

        var id: String { name }
        var total: Double { Double(downloaded) + Double(uploaded) }
    }

    private var rows: [Row] {
        var result = usage.networks.map { name, value in
            Row(
                name: name,
                downloaded: value.downloadedBytes,
                uploaded: value.uploadedBytes,
                isCurrent: name == currentNetworkName,
                isFallback: name == WiFiNetworkReader.fallbackName
            )
        }

        let attributedDownload = usage.networks.values.reduce(UInt64(0)) {
            Self.adding($0, $1.downloadedBytes)
        }
        let attributedUpload = usage.networks.values.reduce(UInt64(0)) {
            Self.adding($0, $1.uploadedBytes)
        }
        if usage.downloadedBytes > attributedDownload || usage.uploadedBytes > attributedUpload {
            result.append(
                Row(
                    name: "未分类",
                    downloaded: usage.downloadedBytes > attributedDownload
                        ? usage.downloadedBytes - attributedDownload : 0,
                    uploaded: usage.uploadedBytes > attributedUpload
                        ? usage.uploadedBytes - attributedUpload : 0,
                    isCurrent: false,
                    isFallback: true
                )
            )
        }

        result.sort {
            if $0.isCurrent != $1.isCurrent { return $0.isCurrent }
            return $0.total > $1.total
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            totals
            detailCard
        }
        .padding(16)
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 27, height: 27)
                    .background(
                        Circle().fill(Color.primary.opacity(0.065))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 2) {
                Text("今日网络流量")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text("按连接的 Wi-Fi 分开统计")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Image(systemName: "wifi")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(0.05)))
        }
    }

    private var totals: some View {
        HStack(spacing: 10) {
            totalCard(
                title: "今日下载",
                icon: "arrow.down",
                bytes: usage.downloadedBytes,
                color: downloadColor
            )
            totalCard(
                title: "今日上传",
                icon: "arrow.up",
                bytes: usage.uploadedBytes,
                color: uploadColor
            )
        }
    }

    private func totalCard(
        title: String,
        icon: String,
        bytes: UInt64,
        color: Color
    ) -> some View {
        let value = TrafficFormatter.bytesValue(bytes)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 8.5, weight: .bold))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(color)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.number)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .monospacedDigit()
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

    private var detailCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("网络明细")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Text(rows.isEmpty ? "暂无记录" : "\(rows.count) 个网络")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }

            if rows.isEmpty {
                emptyState
            } else if rows.count > 4 {
                ScrollView(.vertical, showsIndicators: false) {
                    rowsStack
                }
                footnote
            } else {
                rowsStack
                Spacer(minLength: 0)
                footnote
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(0.042))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.055), lineWidth: 0.5)
        )
    }

    private var rowsStack: some View {
        VStack(spacing: 8) {
            ForEach(rows) { row in
                rowView(row)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private var footnote: some View {
        Text("流量按采样时连接的 Wi-Fi 归属")
            .font(.system(size: 8.5))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(.secondary)
            Text("今天还没有流量记录")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func rowView(_ row: Row) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(row.isCurrent ? downloadColor.opacity(0.13) : Color.primary.opacity(0.06))
                Image(systemName: row.isFallback ? "wifi.slash" : "wifi")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(row.isCurrent ? downloadColor : Color.secondary)
            }
            .frame(width: 27, height: 27)

            VStack(alignment: .leading, spacing: 3) {
                Text(row.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if row.isCurrent {
                    Text("当前网络")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(downloadColor)
                } else {
                    Text(row.name == "未分类" ? "旧版本累计" : "历史网络")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 3) {
                valueLine(symbol: "↓", bytes: row.downloaded, color: downloadColor)
                valueLine(symbol: "↑", bytes: row.uploaded, color: uploadColor)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(row.isCurrent ? downloadColor.opacity(0.055) : Color.primary.opacity(0.032))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    row.isCurrent ? downloadColor.opacity(0.18) : Color.clear,
                    lineWidth: 0.5
                )
        )
        .accessibilityElement(children: .combine)
    }

    private func valueLine(symbol: String, bytes: UInt64, color: Color) -> some View {
        let value = TrafficFormatter.bytesValue(bytes)
        return Text("\(symbol) \(value.compactText)")
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private static func adding(_ value: UInt64, _ increment: UInt64) -> UInt64 {
        let (sum, overflow) = value.addingReportingOverflow(increment)
        return overflow ? UInt64.max : sum
    }
}
