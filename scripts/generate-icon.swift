import AppKit
import CoreGraphics
import Foundation

// Draws the 1024×1024 master artwork. `scripts/generate-icon.sh` downsamples it
// into every size required by `iconutil`.
let canvas: CGFloat = 1024
let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(canvas),
    pixelsHigh: Int(canvas),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = graphics
let ctx = graphics.cgContext

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.clear(CGRect(x: 0, y: 0, width: canvas, height: canvas))

let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(
    roundedRect: body,
    cornerWidth: 186,
    cornerHeight: 186,
    transform: nil
)

// Soft drop shadow under the icon tile.
ctx.saveGState()
ctx.setShadow(
    offset: CGSize(width: 0, height: -16),
    blur: 42,
    color: NSColor.black.withAlphaComponent(0.38).cgColor
)
ctx.addPath(bodyPath)
ctx.setFillColor(NSColor(calibratedRed: 0.02, green: 0.05, blue: 0.10, alpha: 1).cgColor)
ctx.fillPath()
ctx.restoreGState()

// Tile gradient: deep navy through indigo into teal.
ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()

let space = CGColorSpaceCreateDeviceRGB()
let gradient = CGGradient(
    colorsSpace: space,
    colors: [
        NSColor(calibratedRed: 0.055, green: 0.10, blue: 0.24, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.10, green: 0.25, blue: 0.52, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.04, green: 0.42, blue: 0.40, alpha: 1).cgColor
    ] as CFArray,
    locations: [0.0, 0.54, 1.0]
)!
ctx.drawLinearGradient(
    gradient,
    start: CGPoint(x: 130, y: 920),
    end: CGPoint(x: 900, y: 110),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)

// Glow behind each arrow.
func glow(center: CGPoint, radius: CGFloat, color: NSColor) {
    let colors = [color.withAlphaComponent(0.36).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
    let radial = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!
    ctx.drawRadialGradient(
        radial,
        startCenter: center,
        startRadius: 0,
        endCenter: center,
        endRadius: radius,
        options: []
    )
}
glow(center: CGPoint(x: 364, y: 548), radius: 280, color: NSColor(calibratedRed: 0.10, green: 0.84, blue: 0.62, alpha: 1))
glow(center: CGPoint(x: 660, y: 450), radius: 280, color: NSColor(calibratedRed: 0.20, green: 0.58, blue: 1.0, alpha: 1))

// Faint measurement grid.
ctx.setLineWidth(2)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.06).cgColor)
for step in stride(from: 160.0, through: 864.0, by: 96.0) {
    ctx.move(to: CGPoint(x: step, y: 100))
    ctx.addLine(to: CGPoint(x: step, y: 924))
    ctx.move(to: CGPoint(x: 100, y: step))
    ctx.addLine(to: CGPoint(x: 924, y: step))
}
ctx.strokePath()

// One subtle waveform running behind the arrows.
let wave = CGMutablePath()
wave.move(to: CGPoint(x: 150, y: 300))
for x in stride(from: 150.0, through: 874.0, by: 4.0) {
    let progress = (x - 150) / 724
    let y = 300 + sin(progress * .pi * 3.2) * 46 + sin(progress * .pi * 7.0) * 16
    wave.addLine(to: CGPoint(x: x, y: y))
}
ctx.addPath(wave)
ctx.setLineWidth(3)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.16).cgColor)
ctx.strokePath()

ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.setLineWidth(68)

let green = NSColor(calibratedRed: 0.22, green: 0.91, blue: 0.68, alpha: 1).cgColor
let blue = NSColor(calibratedRed: 0.32, green: 0.70, blue: 1.0, alpha: 1).cgColor

// Upload arrow, pointing up.
ctx.setStrokeColor(green)
ctx.move(to: CGPoint(x: 364, y: 354))
ctx.addLine(to: CGPoint(x: 364, y: 648))
ctx.strokePath()

ctx.move(to: CGPoint(x: 282, y: 566))
ctx.addLine(to: CGPoint(x: 364, y: 682))
ctx.addLine(to: CGPoint(x: 446, y: 566))
ctx.strokePath()

// Download arrow, pointing down.
ctx.setStrokeColor(blue)
ctx.move(to: CGPoint(x: 660, y: 670))
ctx.addLine(to: CGPoint(x: 660, y: 376))
ctx.strokePath()

ctx.move(to: CGPoint(x: 578, y: 458))
ctx.addLine(to: CGPoint(x: 660, y: 342))
ctx.addLine(to: CGPoint(x: 742, y: 458))
ctx.strokePath()

// Top-edge sheen.
let sheen = CGGradient(
    colorsSpace: space,
    colors: [
        NSColor.white.withAlphaComponent(0.18).cgColor,
        NSColor.white.withAlphaComponent(0.0).cgColor
    ] as CFArray,
    locations: [0, 1]
)!
ctx.drawLinearGradient(
    sheen,
    start: CGPoint(x: 512, y: 924),
    end: CGPoint(x: 512, y: 640),
    options: []
)

ctx.restoreGState()

// Crisp inner rim.
ctx.addPath(bodyPath)
ctx.setLineWidth(3)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.20).cgColor)
ctx.strokePath()

NSGraphicsContext.restoreGraphicsState()

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Resources/icon-1024.png")
try FileManager.default.createDirectory(
    at: output.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
guard let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Could not encode PNG")
}
try png.write(to: output)
print("Wrote \(output.path)")
