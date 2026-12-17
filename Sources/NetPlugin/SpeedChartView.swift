import NetPluginCore
import SwiftUI

struct SpeedChartView: View {
    let samples: [SpeedSample]

    private let window: TimeInterval = 30 * 60
    private let maximumGap: TimeInterval = 8
    private let downloadColor = Color(red: 0.16, green: 0.50, blue: 1.0)
    private let uploadColor = Color(red: 0.08, green: 0.70, blue: 0.48)

    private struct Series {
        let color: Color
        let value: (SpeedSample) -> Double
    }

    var body: some View {
        Canvas { context, size in
            draw(context: &context, size: size)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("过去三十分钟的下载和上传速率折线图")
    }

    private func draw(context: inout GraphicsContext, size: CGSize) {
        let now = Date()
        let cutoff = now.addingTimeInterval(-window)
        let visibleSamples = samples.filter { $0.date >= cutoff && $0.date <= now.addingTimeInterval(1) }
        let maxValue = niceMaximum(for: visibleSamples)
        let ticks = yTicks(maxValue: maxValue)
        let gutter = labelGutter(context: &context, ticks: ticks, width: size.width)

        let plot = CGRect(
            x: 2 + gutter,
            y: 18,
            width: max(1, size.width - 4 - gutter),
            height: max(1, size.height - 38)
        )

        drawGrid(context: &context, plot: plot, maxValue: maxValue, ticks: ticks, size: size)

        guard visibleSamples.count > 1 else {
            let label = Text("正在采集…")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            context.draw(label, at: CGPoint(x: plot.midX, y: plot.midY))
            return
        }

        let series = [
            Series(color: downloadColor, value: { $0.download }),
            Series(color: uploadColor, value: { $0.upload })
        ]

        for item in series {
            drawSeries(
                context: &context,
                item: item,
                samples: visibleSamples,
                plot: plot,
                maxValue: maxValue,
                now: now
            )
        }
    }

    private func yTicks(maxValue: Double) -> [Double] {
        [0, 0.25, 0.5, 0.75, 1.0].map { $0 * maxValue }
    }

    private func yLabelFont(isMajor: Bool) -> Font {
        .system(size: 8, weight: isMajor ? .medium : .regular, design: .monospaced)
    }

    /// Width of the left axis gutter, measured from the widest tick label so
    /// long labels such as "1023 MB/s" never overlap the plot.
    private func labelGutter(context: inout GraphicsContext, ticks: [Double], width: CGFloat) -> CGFloat {
        var widest: CGFloat = 0
        for tick in ticks {
            let label = Text(TrafficFormatter.rate(tick))
                .font(yLabelFont(isMajor: tick == ticks.last))
                .foregroundStyle(.secondary)
            let measured = context.resolve(label).measure(in: CGSize(width: 400, height: 40))
            widest = max(widest, measured.width)
        }
        let limit = max(18, width * 0.45)
        return min(max(18, widest.rounded(.up) + 4), limit)
    }

    private func drawGrid(
        context: inout GraphicsContext,
        plot: CGRect,
        maxValue: Double,
        ticks: [Double],
        size: CGSize
    ) {
        let lineColor = Color.primary.opacity(0.10)
        let labelColor = Color.secondary

        for tick in ticks {
            let fraction = maxValue > 0 ? tick / maxValue : 0
            let y = plot.maxY - plot.height * CGFloat(fraction)
            var path = Path()
            path.move(to: CGPoint(x: plot.minX, y: y))
            path.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(
                path,
                with: .color(lineColor),
                style: StrokeStyle(lineWidth: 0.5, dash: [2, 3])
            )

            let tickLabel = Text(TrafficFormatter.rate(tick))
                .font(yLabelFont(isMajor: tick == maxValue))
                .foregroundStyle(labelColor)
            context.draw(
                tickLabel,
                at: CGPoint(x: plot.minX - 4, y: y),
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

        let xLabels: [(String, UnitPoint, CGFloat)] = [
            ("30 分钟前", .topLeading, plot.minX),
            ("20 分钟前", .top, plot.minX + plot.width / 3),
            ("10 分钟前", .top, plot.minX + plot.width * 2 / 3),
            ("现在", .topTrailing, plot.maxX)
        ]

        for (text, anchor, x) in xLabels {
            let label = Text(text)
                .font(.system(size: 8.5, weight: .regular, design: .monospaced))
                .foregroundStyle(labelColor)
            context.draw(
                label,
                at: CGPoint(x: x, y: size.height - 1),
                anchor: anchor
            )
        }
    }

    private func drawSeries(
        context: inout GraphicsContext,
        item: Series,
        samples: [SpeedSample],
        plot: CGRect,
        maxValue: Double,
        now: Date
    ) {
        let cutoff = now.addingTimeInterval(-window)
        var segments: [[CGPoint]] = []
        var current: [CGPoint] = []
        var previousDate: Date?

        for sample in samples {
            let x = plot.minX + CGFloat(sample.date.timeIntervalSince(cutoff) / window) * plot.width
            let clampedValue = min(max(item.value(sample), 0), maxValue)
            let y = plot.maxY - CGFloat(clampedValue / maxValue) * plot.height
            let point = CGPoint(
                x: min(max(x, plot.minX), plot.maxX),
                y: min(max(y, plot.minY), plot.maxY)
            )

            if let previousDate, sample.date.timeIntervalSince(previousDate) > maximumGap {
                if !current.isEmpty { segments.append(current) }
                current = [point]
            } else {
                current.append(point)
            }
            previousDate = sample.date
        }

        if !current.isEmpty {
            segments.append(current)
        }

        for segment in segments {
            guard segment.count > 1 else { continue }

            var fillPath = Path()
            fillPath.move(to: CGPoint(x: segment[0].x, y: plot.maxY))
            for point in segment {
                fillPath.addLine(to: point)
            }
            fillPath.addLine(to: CGPoint(x: segment[segment.count - 1].x, y: plot.maxY))
            fillPath.closeSubpath()

            context.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(colors: [
                        item.color.opacity(0.24),
                        item.color.opacity(0.015)
                    ]),
                    startPoint: CGPoint(x: 0, y: plot.minY),
                    endPoint: CGPoint(x: 0, y: plot.maxY)
                )
            )

            var linePath = Path()
            linePath.move(to: segment[0])
            for point in segment.dropFirst() {
                linePath.addLine(to: point)
            }
            context.stroke(
                linePath,
                with: .color(item.color),
                style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
            )
        }

        if let lastDate = samples.last?.date,
           now.timeIntervalSince(lastDate) < 6,
           let lastPoint = segments.last?.last {
            let dotRect = CGRect(
                x: lastPoint.x - 2.4,
                y: lastPoint.y - 2.4,
                width: 4.8,
                height: 4.8
            )
            context.fill(Path(ellipseIn: dotRect), with: .color(item.color))
            let innerRect = dotRect.insetBy(dx: 1.3, dy: 1.3)
            context.fill(Path(ellipseIn: innerRect), with: .color(.white.opacity(0.85)))
        }
    }

    private func niceMaximum(for samples: [SpeedSample]) -> Double {
        let peak = samples.reduce(0.0) { partial, sample in
            max(partial, sample.download, sample.upload)
        }
        let baseline = max(peak, 64 * 1024)

        var unit = 1.0
        while baseline / unit >= 1024, unit < 1024 * 1024 * 1024 {
            unit *= 1024
        }

        let scaled = baseline / unit
        let steps: [Double] = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000]
        let step = steps.first { scaled <= $0 } ?? 10000
        return step * unit
    }
}
