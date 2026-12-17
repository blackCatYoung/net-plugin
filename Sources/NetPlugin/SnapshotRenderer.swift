#if DEBUG
import AppKit
import SwiftUI

@MainActor
enum SnapshotRenderer {
    static func renderAll(
        monitor: NetworkMonitor,
        loginManager: LaunchAtLoginManager,
        homeMode: HomeModeManager,
        directory: URL
    ) {
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        renderPopover(
            monitor: monitor,
            loginManager: loginManager,
            homeMode: homeMode,
            startsWithBreakdown: false,
            fileName: "popover.png",
            to: directory
        )
        renderPopover(
            monitor: monitor,
            loginManager: loginManager,
            homeMode: homeMode,
            startsWithBreakdown: true,
            fileName: "popover-breakdown.png",
            to: directory
        )
        renderPopover(
            monitor: monitor,
            loginManager: loginManager,
            homeMode: HomeModeManager(isDemo: true, previewEnabled: true),
            startsWithBreakdown: false,
            fileName: "popover-home.png",
            to: directory
        )
        renderStatusItem(to: directory)
    }

    private static func renderPopover(
        monitor: NetworkMonitor,
        loginManager: LaunchAtLoginManager,
        homeMode: HomeModeManager,
        startsWithBreakdown: Bool,
        fileName: String,
        to directory: URL
    ) {
        let content = PopoverView(
            monitor: monitor,
            loginManager: loginManager,
            homeMode: homeMode,
            startsWithBreakdown: startsWithBreakdown
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
        .background(Color(nsColor: .windowBackgroundColor))

        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        renderer.isOpaque = true

        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:])
        else {
            fputs("snapshot: could not render popover\n", stderr)
            return
        }

        let url = directory.appendingPathComponent(fileName)
        try? png.write(to: url)
        print("Wrote \(url.path)")
    }

    private static func renderStatusItem(to directory: URL) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let view = SpeedStatusView(frame: NSRect(
            x: 0,
            y: 0,
            width: SpeedStatusView.preferredWidth,
            height: 22
        ))
        view.update(download: 12_400_000, upload: 2_300_000)
        view.appearance = NSAppearance(named: .darkAqua)

        let scale: CGFloat = 1
        let width = Int(view.bounds.width * scale)
        let height = Int(view.bounds.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return
        }
        rep.size = view.bounds.size

        guard let graphics = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics

        NSColor(calibratedWhite: 0.13, alpha: 1).setFill()
        view.bounds.fill()
        view.displayIgnoringOpacity(view.bounds, in: graphics)

        NSGraphicsContext.restoreGraphicsState()

        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let url = directory.appendingPathComponent("status-item.png")
        try? png.write(to: url)
        print("Wrote \(url.path)")
    }
}
#endif
