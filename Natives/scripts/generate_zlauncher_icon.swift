import AppKit
import CoreGraphics
import Foundation

let size = 1024
let outputPath = CommandLine.arguments.dropFirst().first ??
    "Natives/Assets.xcassets/AppIcon-Light.appiconset/ZLauncher-1024.png"

func color(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255.0,
        green: CGFloat((hex >> 8) & 0xFF) / 255.0,
        blue: CGFloat(hex & 0xFF) / 255.0,
        alpha: alpha
    )
}

func makeRoundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

guard let graphics = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext else {
    fatalError("Could not create the Z Launcher icon rendering context.")
}

graphics.saveGState()
graphics.interpolationQuality = .high
graphics.setAllowsAntialiasing(true)
graphics.setShouldAntialias(true)

// Full-bleed navy backdrop. iOS applies the rounded mask itself.
let backgroundColors = [
    color(0x07142E),
    color(0x0B1E43),
    color(0x061027)
] as CFArray
let backgroundGradient = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: backgroundColors,
    locations: [0.0, 0.52, 1.0]
)!
graphics.drawLinearGradient(
    backgroundGradient,
    start: CGPoint(x: 0, y: size),
    end: CGPoint(x: size, y: 0),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)

// Subtle geometric corner panels.
graphics.setFillColor(color(0x0A4A95, alpha: 0.22))
var corner = CGMutablePath()
corner.move(to: CGPoint(x: 0, y: size))
corner.addLine(to: CGPoint(x: 370, y: size))
corner.addLine(to: CGPoint(x: 0, y: size - 370))
corner.closeSubpath()
graphics.addPath(corner)
graphics.fillPath()

graphics.setFillColor(color(0x0788B9, alpha: 0.18))
corner = CGMutablePath()
corner.move(to: CGPoint(x: size, y: 0))
corner.addLine(to: CGPoint(x: size - 370, y: 0))
corner.addLine(to: CGPoint(x: size, y: 370))
corner.closeSubpath()
graphics.addPath(corner)
graphics.fillPath()

// A custom Z glyph, built from vector geometry and a cyan-to-electric-blue gradient.
let zPath = CGMutablePath()
zPath.move(to: CGPoint(x: 160, y: 779))
zPath.addLine(to: CGPoint(x: 865, y: 779))
zPath.addLine(to: CGPoint(x: 865, y: 654))
zPath.addLine(to: CGPoint(x: 462, y: 374))
zPath.addLine(to: CGPoint(x: 865, y: 374))
zPath.addLine(to: CGPoint(x: 865, y: 244))
zPath.addLine(to: CGPoint(x: 150, y: 244))
zPath.addLine(to: CGPoint(x: 150, y: 374))
zPath.addLine(to: CGPoint(x: 555, y: 654))
zPath.addLine(to: CGPoint(x: 160, y: 654))
zPath.closeSubpath()

graphics.saveGState()
graphics.addPath(zPath)
graphics.setShadow(offset: .zero, blur: 38, color: color(0x00CFF8, alpha: 0.48))
graphics.setFillColor(color(0x00D5F0))
graphics.fillPath()
graphics.restoreGState()

graphics.saveGState()
graphics.addPath(zPath)
graphics.clip()
let zColors = [
    color(0x26F5E9),
    color(0x08C9F4),
    color(0x155DEB)
] as CFArray
let zGradient = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: zColors,
    locations: [0.0, 0.5, 1.0]
)!
graphics.drawLinearGradient(
    zGradient,
    start: CGPoint(x: 170, y: 800),
    end: CGPoint(x: 880, y: 230),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)
graphics.restoreGState()

// A fine top-edge glint gives the Z some depth without a heavy outline.
graphics.addPath(zPath)
graphics.setStrokeColor(color(0xC4FFFF, alpha: 0.72))
graphics.setLineWidth(4.0)
graphics.strokePath()

// Small pixel accents echo the game's block language.
for (rect, fill) in [
    (CGRect(x: 84, y: 850, width: 70, height: 70), color(0x14D9F3, alpha: 0.9)),
    (CGRect(x: 188, y: 820, width: 28, height: 28), color(0x0C9CF3, alpha: 0.8)),
    (CGRect(x: 858, y: 114, width: 74, height: 74), color(0x13DCEB, alpha: 0.92)),
    (CGRect(x: 812, y: 202, width: 26, height: 26), color(0x1377D8, alpha: 0.8))
] {
    graphics.addPath(makeRoundedRect(rect, radius: 6))
    graphics.setFillColor(fill)
    graphics.fillPath()
}

graphics.restoreGState()

guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Could not encode the Z Launcher icon as PNG.")
}
let outputURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
try pngData.write(to: outputURL, options: .atomic)
print("Generated Z Launcher app icon: \(outputURL.path) (\(size)x\(size))")
