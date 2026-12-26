#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

struct IconSpec {
    let filename: String
    let pointSize: Int
    let scale: Int
    var pixelSize: Int { pointSize * scale }
}

let specs: [IconSpec] = [
    IconSpec(filename: "icon_16x16.png", pointSize: 16, scale: 1),
    IconSpec(filename: "icon_16x16@2x.png", pointSize: 16, scale: 2),
    IconSpec(filename: "icon_32x32.png", pointSize: 32, scale: 1),
    IconSpec(filename: "icon_32x32@2x.png", pointSize: 32, scale: 2),
    IconSpec(filename: "icon_128x128.png", pointSize: 128, scale: 1),
    IconSpec(filename: "icon_128x128@2x.png", pointSize: 128, scale: 2),
    IconSpec(filename: "icon_256x256.png", pointSize: 256, scale: 1),
    IconSpec(filename: "icon_256x256@2x.png", pointSize: 256, scale: 2),
    IconSpec(filename: "icon_512x512.png", pointSize: 512, scale: 1),
    IconSpec(filename: "icon_512x512@2x.png", pointSize: 512, scale: 2),
]

let scriptURL = URL(fileURLWithPath: #filePath)
let projectRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = projectRoot.appendingPathComponent("Resources", isDirectory: true)
let iconsetDir = resourcesDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns", isDirectory: false)

let fm = FileManager.default
try fm.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
try? fm.removeItem(at: iconsetDir)
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func renderIcon(spec: IconSpec, to url: URL) throws {
    let size = CGFloat(spec.pointSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: spec.pixelSize,
        pixelsHigh: spec.pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "TailDroidIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "TailDroidIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext

    // macOS app icon inset & continuous squircle-like rounded rect
    let inset = size * 0.08
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle drop shadow for depth
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.02), blur: size * 0.04, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    ctx.addPath(path)
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle and draw blue-to-teal gradient
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        NSColor(calibratedRed: 0.07, green: 0.42, blue: 0.96, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.05, green: 0.72, blue: 0.74, alpha: 1.0).cgColor,
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Subtle inner highlight border
    ctx.addPath(path)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.25).cgColor)
    ctx.setLineWidth(max(1.0, size * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    // Draw white SF Symbol `iphone.radiowaves.left.and.right`
    let symbolPointSize = size * 0.44
    let config = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .medium)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    if let symbol = NSImage(systemSymbolName: "iphone.radiowaves.left.and.right", accessibilityDescription: "TailDroid")?.withSymbolConfiguration(config) {
        let symSize = symbol.size
        let drawRect = NSRect(
            x: (size - symSize.width) / 2.0,
            y: (size - symSize.height) / 2.0,
            width: symSize.width,
            height: symSize.height
        )
        symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "TailDroidIcon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try pngData.write(to: url)
}

for spec in specs {
    let outURL = iconsetDir.appendingPathComponent(spec.filename)
    try renderIcon(spec: spec, to: outURL)
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
try process.run()
process.waitUntilExit()

if process.terminationStatus != 0 {
    fputs("error: iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}

try? fm.removeItem(at: iconsetDir)
print("Generated \(icnsURL.path)")
