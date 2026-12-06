// Draws the app icon. Usage: swift scripts/make-icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let space = CGColorSpaceCreateDeviceRGB()
let context = CGContext(
    data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r / 255, g / 255, b / 255, a])!
}

// macOS icon grid: an 824pt rounded square centred in the 1024pt canvas.
let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
let platePath = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0, 0, 0, 0.35))
context.addPath(platePath)
context.setFillColor(color(20, 22, 34))
context.fillPath()
context.restoreGState()

context.saveGState()
context.addPath(platePath)
context.clip()
let background = CGGradient(
    colorsSpace: space,
    colors: [color(44, 48, 74), color(15, 16, 26)] as CFArray, locations: [0, 1])!
context.drawLinearGradient(
    background, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
// A soft highlight from the top-left, like light catching glass.
let glow = CGGradient(
    colorsSpace: space,
    colors: [color(140, 170, 255, 0.28), color(140, 170, 255, 0)] as CFArray, locations: [0, 1])!
context.drawRadialGradient(
    glow, startCenter: CGPoint(x: 300, y: 860), startRadius: 0,
    endCenter: CGPoint(x: 300, y: 860), endRadius: 620, options: [])
context.restoreGState()

// Two gauges sharing a centre: weekly outside, 5-hour inside. Each sweeps 270°, open at the bottom.
let center = CGPoint(x: 512, y: 496)
let start: CGFloat = .pi * 1.25
let sweep: CGFloat = .pi * 1.5

func arc(radius: CGFloat, width: CGFloat, fraction: CGFloat, stroke: CGColor) {
    context.setLineWidth(width)
    context.setLineCap(.round)
    context.setStrokeColor(stroke)
    context.addArc(
        center: center, radius: radius, startAngle: start, endAngle: start - sweep * fraction,
        clockwise: true)
    context.strokePath()
}

arc(radius: 262, width: 76, fraction: 1, stroke: color(255, 255, 255, 0.10))
arc(radius: 262, width: 76, fraction: 0.72, stroke: color(126, 178, 255))
arc(radius: 150, width: 76, fraction: 1, stroke: color(255, 255, 255, 0.10))
arc(radius: 150, width: 76, fraction: 0.45, stroke: color(240, 132, 92))

// A hairline rim so the plate reads on dark wallpapers.
context.addPath(CGPath(
    roundedRect: plate.insetBy(dx: 2, dy: 2), cornerWidth: 184, cornerHeight: 184, transform: nil))
context.setStrokeColor(color(255, 255, 255, 0.14))
context.setLineWidth(4)
context.strokePath()

let image = NSBitmapImageRep(cgImage: context.makeImage()!)
try! image.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
