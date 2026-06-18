#!/usr/bin/env swift
import AppKit

// Phase 7: rendert das bisher programmatisch gezeichnete App-Icon
// (Verlaufs-Panel + SF-Symbol „speedometer") einmalig als 1024×1024-PNG.
// Daraus baut scripts/make-appicon.sh den Asset-Katalog (.appiconset).
//
// Aufruf:  swift scripts/render-icon.swift <out.png> [pixelGröße]

func renderIcon(size px: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(px),
        pixelsHigh: Int(px),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)

    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx

    let size = NSSize(width: px, height: px)
    // Relative Maße aus dem Original (512er-Entwurf) auf die Zielgröße skaliert.
    let scale = px / 512.0
    let panel = NSRect(origin: .zero, size: size).insetBy(dx: 28 * scale, dy: 28 * scale)
    let shape = NSBezierPath(roundedRect: panel, xRadius: 104 * scale, yRadius: 104 * scale)
    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.30, green: 0.45, blue: 0.95, alpha: 1),
        NSColor(calibratedRed: 0.45, green: 0.20, blue: 0.75, alpha: 1)
    ])
    gradient?.draw(in: shape, angle: -90)

    if let symbol = NSImage(systemSymbolName: "speedometer", accessibilityDescription: nil) {
        let glyphBox = 300 * scale
        let config = NSImage.SymbolConfiguration(pointSize: glyphBox, weight: .semibold)
            .applying(.init(paletteColors: [.white]))
        let glyph = symbol.withSymbolConfiguration(config) ?? symbol
        let gs = glyph.size
        let s = min(glyphBox / gs.width, glyphBox / gs.height)
        let drawSize = NSSize(width: gs.width * s, height: gs.height * s)
        let origin = NSPoint(
            x: (size.width - drawSize.width) / 2,
            y: (size.height - drawSize.height) / 2
        )
        glyph.draw(in: NSRect(origin: origin, size: drawSize))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write(Data("usage: render-icon.swift <out.png> [size]\n".utf8))
    exit(2)
}
let outPath = args[1]
let px = args.count >= 3 ? (Double(args[2]) ?? 1024) : 1024

let rep = renderIcon(size: CGFloat(px))
guard let data = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("PNG-Encoding fehlgeschlagen\n".utf8))
    exit(1)
}
try data.write(to: URL(fileURLWithPath: outPath))
print("wrote \(outPath) (\(Int(px))px)")
