import AppKit
import Combine
import NetPluginCore
import SwiftUI

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let statusView: SpeedStatusView
    private let popover: NSPopover
    private let monitor: NetworkMonitor
    private let loginManager: LaunchAtLoginManager
    private let homeMode: HomeModeManager
    private var cancellables: Set<AnyCancellable> = []

    init(
        monitor: NetworkMonitor,
        loginManager: LaunchAtLoginManager,
        homeMode: HomeModeManager
    ) {
        self.monitor = monitor
        self.loginManager = loginManager
        self.homeMode = homeMode
        statusItem = NSStatusBar.system.statusItem(withLength: SpeedStatusView.preferredWidth)
        statusView = SpeedStatusView(frame: NSRect(
            x: 0,
            y: 0,
            width: SpeedStatusView.preferredWidth,
            height: 22
        ))

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = Self.makeContentViewController(
            monitor: monitor,
            loginManager: loginManager,
            homeMode: homeMode
        )
        popover.contentSize = NSSize(
            width: PopoverMetrics.width,
            height: PopoverMetrics.height
        )
        self.popover = popover

        super.init()
        popover.delegate = self

        if let button = statusItem.button {
            button.title = ""
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.addSubview(statusView)
            statusView.frame = button.bounds
            button.setAccessibilityLabel("网络流量")
        }

        monitor.$downloadSpeed
            .combineLatest(monitor.$uploadSpeed)
            .sink { [weak self] download, upload in
                self?.statusView.update(download: download, upload: upload)
            }
            .store(in: &cancellables)
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        showPopover()
    }

    /// Used by the status item action and by the `--show-popover` preview flag.
    func showPopover() {
        guard let button = statusItem.button, !popover.isShown else { return }

        if popover.contentViewController == nil {
            popover.contentViewController = Self.makeContentViewController(
                monitor: monitor,
                loginManager: loginManager,
                homeMode: homeMode
            )
        }

        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        // Recreate the page next time so the popover always opens on the main view.
        popover.contentViewController = nil
    }

    private static func makeContentViewController(
        monitor: NetworkMonitor,
        loginManager: LaunchAtLoginManager,
        homeMode: HomeModeManager
    ) -> NSViewController {
        let hostingController = NSHostingController(
            rootView: PopoverView(
                monitor: monitor,
                loginManager: loginManager,
                homeMode: homeMode
            )
        )
        hostingController.view.frame = NSRect(
            x: 0,
            y: 0,
            width: PopoverMetrics.width,
            height: PopoverMetrics.height
        )
        return hostingController
    }
}

final class SpeedStatusView: NSView {
    static let preferredWidth: CGFloat = {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let widest = max(
            ("↑ 999.9MB/s" as NSString).size(withAttributes: attributes).width,
            ("↓ 999.9MB/s" as NSString).size(withAttributes: attributes).width
        )
        return ceil(widest) + 9
    }()

    private let font = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold)
    private var download: Double = 0
    private var upload: Double = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Let the enclosing NSStatusBarButton receive every click.
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func update(download: Double, upload: Double) {
        self.download = download
        self.upload = upload
        needsDisplay = true

        let downText = TrafficFormatter.rateValue(download).text
        let upText = TrafficFormatter.rateValue(upload).text
        superview?.setAccessibilityLabel("网络流量，下载 \(downText)，上传 \(upText)")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.labelColor
        ]

        let upLine = "↑ " + TrafficFormatter.rateValue(upload).compactText
        let downLine = "↓ " + TrafficFormatter.rateValue(download).compactText

        let upSize = (upLine as NSString).size(withAttributes: attributes)
        let downSize = (downLine as NSString).size(withAttributes: attributes)

        let topY = max(1, bounds.height - upSize.height - 1)
        let bottomY: CGFloat = 1

        (upLine as NSString).draw(
            at: NSPoint(x: (bounds.width - upSize.width) / 2, y: topY),
            withAttributes: attributes
        )
        (downLine as NSString).draw(
            at: NSPoint(x: (bounds.width - downSize.width) / 2, y: bottomY),
            withAttributes: attributes
        )
    }
}
