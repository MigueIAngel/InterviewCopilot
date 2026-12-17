import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_icns>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]

func renderIconPNG(pixelSize: Int) -> Data? {
    let scale = CGFloat(pixelSize) / 1024.0
    let rect = CGRect(x: 0, y: 0, width: 1024, height: 1024)

    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        return nil
    }

    ctx.scaleBy(x: scale, y: scale)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let inset: CGFloat = 92
    let iconRect = rect.insetBy(dx: inset, dy: inset)
    let cornerRadius: CGFloat = 192
    let bgPath = CGPath(roundedRect: iconRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Drop shadow behind icon
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.10, blue: 0.22, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient background inside squircle
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.09, green: 0.11, blue: 0.27, alpha: 1.0),
        CGColor(red: 0.16, green: 0.24, blue: 0.58, alpha: 1.0),
        CGColor(red: 0.06, green: 0.56, blue: 0.68, alpha: 1.0)
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: iconRect.minX, y: iconRect.maxY),
            end: CGPoint(x: iconRect.maxX, y: iconRect.minY),
            options: []
        )
    }

    // Top-left glow
    let glowColors = [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.22),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
    ] as CFArray
    if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            radial,
            startCenter: CGPoint(x: iconRect.midX - 120, y: iconRect.maxY - 90),
            startRadius: 20,
            endCenter: CGPoint(x: iconRect.midX - 120, y: iconRect.maxY - 90),
            endRadius: 520,
            options: []
        )
    }

    // Centered audio waveform bars
    let barHeights: [CGFloat] = [140, 270, 410, 310, 450, 250, 150]
    let barWidth: CGFloat = 50
    let barSpacing: CGFloat = 34
    let totalWidth = CGFloat(barHeights.count) * barWidth + CGFloat(barHeights.count - 1) * barSpacing
    let startX = iconRect.midX - totalWidth / 2
    let centerY = iconRect.midY - 12

    for (i, h) in barHeights.enumerated() {
        let x = startX + CGFloat(i) * (barWidth + barSpacing)
        let y = centerY - h / 2
        let barRect = CGRect(x: x, y: y, width: barWidth, height: h)
        let barPath = CGPath(roundedRect: barRect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.25))
        ctx.addPath(barPath)
        if i == 2 || i == 4 {
            ctx.setFillColor(CGColor(red: 0.42, green: 0.96, blue: 0.88, alpha: 0.98))
        } else {
            ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.94))
        }
        ctx.fillPath()
        ctx.restoreGState()
    }

    // AI sparkles
    func drawSparkle(center: CGPoint, radius: CGFloat, color: CGColor) {
        let p = CGMutablePath()
        let inner = radius * 0.26
        p.move(to: CGPoint(x: center.x, y: center.y + radius))
        p.addQuadCurve(to: CGPoint(x: center.x + radius, y: center.y), control: CGPoint(x: center.x + inner, y: center.y + inner))
        p.addQuadCurve(to: CGPoint(x: center.x, y: center.y - radius), control: CGPoint(x: center.x + inner, y: center.y - inner))
        p.addQuadCurve(to: CGPoint(x: center.x - radius, y: center.y), control: CGPoint(x: center.x - inner, y: center.y - inner))
        p.addQuadCurve(to: CGPoint(x: center.x, y: center.y + radius), control: CGPoint(x: center.x - inner, y: center.y + inner))
        p.closeSubpath()

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 18, color: color)
        ctx.addPath(p)
        ctx.setFillColor(color)
        ctx.fillPath()
        ctx.restoreGState()
    }

    drawSparkle(center: CGPoint(x: iconRect.maxX - 175, y: iconRect.maxY - 165), radius: 74, color: CGColor(red: 1.0, green: 0.89, blue: 0.38, alpha: 1.0))
    drawSparkle(center: CGPoint(x: iconRect.maxX - 108, y: iconRect.maxY - 245), radius: 34, color: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.92))

    // Inner rim highlight
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
    ctx.setLineWidth(6)
    ctx.strokePath()
    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])
}

let entries: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("ic11", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

var chunks = Data()
for (fourCC, px) in entries {
    guard let png = renderIconPNG(pixelSize: px) else {
        fputs("Failed to render \(px)px icon\n", stderr)
        exit(1)
    }
    var chunkLen = UInt32(png.count + 8).bigEndian
    chunks.append(fourCC.data(using: .ascii)!)
    chunks.append(Data(bytes: &chunkLen, count: 4))
    chunks.append(png)
}

var icns = Data()
var totalLen = UInt32(chunks.count + 8).bigEndian
icns.append("icns".data(using: .ascii)!)
icns.append(Data(bytes: &totalLen, count: 4))
icns.append(chunks)

do {
    try icns.write(to: URL(fileURLWithPath: outputPath))
} catch {
    fputs("Failed to write .icns: \(error)\n", stderr)
    exit(1)
}
