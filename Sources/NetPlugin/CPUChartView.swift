import NetPluginCore
import SwiftUI

enum CPUMetric {
    case usage
    case temperature
    case power
    case systemPower

    var title: String {
        switch self {
        case .usage: return "占用"
        case .temperature: return "温度"
        case .power: return "CPU / GPU"
        case .systemPower: return "SoC / 整机"
        }
    }

    var color: Color {
        switch self {
        case .usage: return Color(red: 0.52, green: 0.35, blue: 0.96)
        case .temperature: return Color(red: 0.95, green: 0.51, blue: 0.20)
        case .power: return Color(red: 0.52, green: 0.35, blue: 0.96)
        case .systemPower: return Color(red: 0.20, green: 0.71, blue: 0.45)
        }
    }

    /// Colour of the second line in the chart: GPU for the first three, whole
    /// machine for the SoC chart.
    var secondaryColor: Color {
        switch self {
        case .systemPower: return Color(red: 0.97, green: 0.62, blue: 0.18)
        default: return CPUChartView.gpuColor
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .usage: return "过去三十分钟的 CPU 与 GPU 占用率折线图"
        case .temperature: return "过去三十分钟的 CPU 与 GPU 温度折线图"
        case .power: return "过去三十分钟的 CPU 与 GPU 功耗折线图"
        case .systemPower: return "过去三十分钟的 SoC 与整机功耗折线图"
        }
    }

    /// Display smoothing: ten-second grid everywhere, with a narrower kernel
    /// for the slow-moving series so genuine change is not flattened.
    var smoothing: ChartSmoother.Options {
        switch self {
        case .usage: return ChartSmoother.Options(step: 10, sigma: 6)
        case .temperature: return ChartSmoother.Options(step: 10, sigma: 3)
        case .power: return ChartSmoother.Options(step: 10, sigma: 10)
        case .systemPower: return ChartSmoother.Options(step: 10, sigma: 12)
        }
    }
}

struct CPUChartView: View {
    let samples: [CPUSample]
    let metric: CPUMetric

    static let gpuColor = Color(red: 0.09, green: 0.71, blue: 0.75)

    private let window: TimeInterval = 30 * 60
    /// The smoothed grid is 10 s wide; anything beyond three slots is a real
    /// interruption and should not be bridged with a straight line.
    private let maximumGap: TimeInterval = 35

    /// One plotted point: `value` follows the metric's primary color (CPU),
    /// `secondary` is always the GPU reading.
    private struct VisibleSample {
        let date: Date
        let value: Double?
        let secondary: Double?
    }

    var body: some View {
        Canvas { context, size in
            draw(context: &context, size: size)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.accessibilityLabel)
    }

    private func draw(context: inout GraphicsContext, size: CGSize) {
        let gutter: CGFloat = 21
        let plot = CGRect(
            x: 2 + gutter,
            y: 16,
            width: max(1, size.width - 4 - gutter),
            height: max(1, size.height - 32)
        )

        let now = Date()
        let cutoff = now.addingTimeInterval(-window)
        let visible = samples.compactMap { sample -> VisibleSample? in
            guard sample.date >= cutoff,
                  sample.date <= now.addingTimeInterval(1)
            else {
                return nil
            }
            switch metric {
            case .usage:
                return VisibleSample(
                    date: sample.date,
                    value: sample.usage,
                    secondary: sample.gpuUsage
                )
            case .temperature:
                return VisibleSample(
                    date: sample.date,
                    value: sample.temperature,
                    secondary: sample.gpuTemperature
                )
            case .power:
                return VisibleSample(
                    date: sample.date,
                    value: sample.cpuPower,
                    secondary: sample.gpuPower
                )
            case .systemPower:
                return VisibleSample(
                    date: sample.date,
                    value: sample.socPower,
                    secondary: sample.systemPower
                )
            }
        }

        let smoothing = metric.smoothing
        let primary = ChartSmoother.smooth(
            visible.map { ($0.date, $0.value) },
            step: smoothing.step,
            sigma: smoothing.sigma,
            window: window,
            now: now
        )
        let secondary = ChartSmoother.smooth(
            visible.map { ($0.date, $0.secondary) },
            step: smoothing.step,
            sigma: smoothing.sigma,
            window: window,
            now: now
        )

        let values = primary.compactMap(\.value) + secondary.compactMap(\.value)
        let bounds = yBounds(for: values)
        let ticks = yTicks(for: bounds)

        drawGrid(context: &context, plot: plot, bounds: bounds, ticks: ticks, size: size)

        guard !values.isEmpty else {
            let hasRawValue = visible.contains { $0.value != nil || $0.secondary != nil }
            let message: String
            switch metric {
            case .usage:
                message = "正在采集…"
            case .temperature:
                message = hasRawValue ? "正在采集…" : "无传感器数据"
            case .power, .systemPower:
                message = hasRawValue ? "正在采集…" : "暂无功耗数据"
            }
            let label = Text(message)
                .font(.system(size: 8.5))
                .foregroundStyle(.secondary)
            context.draw(label, at: CGPoint(x: plot.midX, y: plot.midY))
            return
        }

        // The secondary series is drawn first and thinner everywhere, so it
        // stays readable when the two curves almost overlap.
        let series: [PlotSeries] = [
            PlotSeries(
                points: secondary,
                color: metric.secondaryColor,
                fillOpacity: 0.13,
                lineWidth: 1.3
            ),
            PlotSeries(
                points: primary,
                color: metric.color,
                fillOpacity: 0.17,
                lineWidth: 1.6
            )
        ]

        drawSeries(
            context: &context,
            series: series,
            plot: plot,
            bounds: bounds,
            now: now
        )
    }

    private func yBounds(for values: [Double]) -> (lower: Double, upper: Double) {
        switch metric {
        case .usage:
            return (0, 100)
        case .temperature:
            let peak = values.max() ?? 60
            let upper = min(110, max(60, ceil(peak / 10) * 10))
            return (20, upper)
        case .power, .systemPower:
            let peak = values.max() ?? 5
            let upper = min(500, max(5, ceil(peak * 1.2 / 5) * 5))
            return (0, upper)
        }
    }

    private func yTicks(for bounds: (lower: Double, upper: Double)) -> [Double] {
        switch metric {
        case .usage:
            return [0, 25, 50, 75, 100]
        case .temperature:
            let span = max(1, bounds.upper - bounds.lower)
            let step = [5.0, 10, 20, 25, 50].first { span / $0 <= 5 } ?? 50
            var values: [Double] = []
            var value = bounds.lower
            while value < bounds.upper - step * 0.4 {
                values.append(value)
                value += step
            }
            values.append(bounds.upper)
            return values
        case .power, .systemPower:
            let span = max(1, bounds.upper - bounds.lower)
            let step = [1.0, 2, 5, 10, 20, 25, 50, 100, 200].first { span / $0 <= 5 } ?? 200
            var values: [Double] = []
            var value = bounds.lower
            while value < bounds.upper - step * 0.4 {
                values.append(value)
                value += step
            }
            values.append(bounds.upper)
            return values
        }
    }

    private func drawGrid(
        context: inout GraphicsContext,
        plot: CGRect,
        bounds: (lower: Double, upper: Double),
        ticks: [Double],
        size: CGSize
    ) {
        let lineColor = Color.primary.opacity(0.10)
        let labelColor = Color.secondary
        let range = max(0.001, bounds.upper - bounds.lower)

        for tick in ticks {
            let fraction = (tick - bounds.lower) / range
            let y = plot.maxY - plot.height * CGFloat(fraction)
            var path = Path()
            path.move(to: CGPoint(x: plot.minX, y: y))
            path.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(
                path,
                with: .color(lineColor),
                style: StrokeStyle(lineWidth: 0.5, dash: [2, 3])
            )

            let isMajor = tick == bounds.upper
            let tickLabel = Text(label(for: tick))
                .font(.system(size: 7, weight: isMajor ? .medium : .regular, design: .monospaced))
                .foregroundStyle(labelColor)
            context.draw(
                tickLabel,
                at: CGPoint(x: plot.minX - 3, y: y),
                anchor: .trailing
            )
        }

        for fraction in [0.0, 1.0 / 3.0, 2.0 / 3.0, 1.0] {
            let x = plot.minX + plot.width * fraction
            var path = Path()
            path.move(to: CGPoint(x: x, y: plot.minY))
            path.addLine(to: CGPoint(x: x, y: plot.maxY))
            context.stroke(path, with: .color(lineColor.opacity(0.6)), lineWidth: 0.4)
        }

        let title = Text(metric.title)
            .font(.system(size: 8, weight: .medium))
            .foregroundStyle(labelColor)
        context.draw(title, at: CGPoint(x: 2, y: 0), anchor: .topLeading)

        let xLabels: [(String, UnitPoint, CGFloat)] = [
            ("30 分前", .topLeading, plot.minX),
            ("现在", .topTrailing, plot.maxX)
        ]
        for (text, anchor, x) in xLabels {
            let xLabel = Text(text)
                .font(.system(size: 7.5, weight: .regular, design: .monospaced))
                .foregroundStyle(labelColor)
            context.draw(
                xLabel,
                at: CGPoint(x: x, y: size.height - 1),
                anchor: anchor
            )
        }
    }

    private struct PlotSeries {
        let points: [(Date, Double?)]
        let color: Color
        let fillOpacity: Double
        let lineWidth: CGFloat
    }

    /// Fills for every series are painted first so no translucent area dims a
    /// neighbouring line, then the strokes, then the live end dots.
    private func drawSeries(
        context: inout GraphicsContext,
        series: [PlotSeries],
        plot: CGRect,
        bounds: (lower: Double, upper: Double),
        now: Date
    ) {
        let prepared = series.map { item in
            (item, pointSegments(series: item.points, plot: plot, bounds: bounds, now: now))
        }

        for (item, segments) in prepared where item.fillOpacity > 0 {
            for segment in segments where segment.count > 1 {
                let path = fillPath(for: segment, plot: plot)
                context.fill(
                    path,
                    with: .linearGradient(
                        Gradient(colors: [
                            item.color.opacity(item.fillOpacity),
                            item.color.opacity(0.015)
                        ]),
                        startPoint: CGPoint(x: 0, y: plot.minY),
                        endPoint: CGPoint(x: 0, y: plot.maxY)
                    )
                )
            }
        }

        for (item, segments) in prepared {
            for segment in segments where segment.count > 1 {
                var path = Path()
                path.move(to: segment[0])
                for point in segment.dropFirst() {
                    path.addLine(to: point)
                }
                context.stroke(
                    path,
                    with: .color(item.color),
                    style: StrokeStyle(lineWidth: item.lineWidth, lineCap: .round, lineJoin: .round)
                )
            }
        }

        for (item, segments) in prepared {
            guard let lastSample = item.points.last(where: { $0.1 != nil }),
                  now.timeIntervalSince(lastSample.0) < 6,
                  let lastPoint = segments.last?.last
            else {
                continue
            }
            let dotRect = CGRect(
                x: lastPoint.x - 2.3,
                y: lastPoint.y - 2.3,
                width: 4.6,
                height: 4.6
            )
            context.fill(Path(ellipseIn: dotRect), with: .color(item.color))
            let innerRect = dotRect.insetBy(dx: 1.25, dy: 1.25)
            context.fill(Path(ellipseIn: innerRect), with: .color(.white.opacity(0.85)))
        }
    }

    private func pointSegments(
        series: [(Date, Double?)],
        plot: CGRect,
        bounds: (lower: Double, upper: Double),
        now: Date
    ) -> [[CGPoint]] {
        guard !series.isEmpty else { return [] }

        let cutoff = now.addingTimeInterval(-window)
        let range = max(0.001, bounds.upper - bounds.lower)
        var segments: [[CGPoint]] = []
        var current: [CGPoint] = []
        var previousDate: Date?

        for (date, value) in series {
            guard let value else {
                if !current.isEmpty { segments.append(current) }
                current = []
                previousDate = nil
                continue
            }
            let x = plot.minX + CGFloat(date.timeIntervalSince(cutoff) / window) * plot.width
            let clamped = min(max(value, bounds.lower), bounds.upper)
            let normalized = (clamped - bounds.lower) / range
            let y = plot.maxY - CGFloat(normalized) * plot.height
            let point = CGPoint(
                x: min(max(x, plot.minX), plot.maxX),
                y: min(max(y, plot.minY), plot.maxY)
            )

            if let previousDate, date.timeIntervalSince(previousDate) > maximumGap {
                if !current.isEmpty { segments.append(current) }
                current = [point]
            } else {
                current.append(point)
            }
            previousDate = date
        }

        if !current.isEmpty {
            segments.append(current)
        }
        return segments
    }

    private func fillPath(for segment: [CGPoint], plot: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: segment[0].x, y: plot.maxY))
        for point in segment {
            path.addLine(to: point)
        }
        path.addLine(to: CGPoint(x: segment[segment.count - 1].x, y: plot.maxY))
        path.closeSubpath()
        return path
    }

    private func label(for value: Double) -> String {
        switch metric {
        case .usage:
            return "\(Int(value.rounded()))%"
        case .temperature:
            return "\(Int(value.rounded()))°"
        case .power, .systemPower:
            return "\(Int(value.rounded()))W"
        }
    }
}
