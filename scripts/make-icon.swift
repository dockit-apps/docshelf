// Renders the DocShelf app icon and packs it into an .icns.
// Usage: swift scripts/make-icon.swift Resources/AppIcon.icns
//
// Design: two leaf-shaped "pages" lean into each other like an open book.
// Where they overlap, a third, brighter tone appears (a translucent-overlap motif),
// on a dark Gruvbox tile.
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.icns")

func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
}

/// Rounded rect with an individual radius per corner (tl, tr, br, bl), in a y-up space.
func leaf(_ r: CGRect, tl: CGFloat, tr: CGFloat, br: CGFloat, bl: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: r.minX + tl, y: r.maxY))
    p.addLine(to: CGPoint(x: r.maxX - tr, y: r.maxY))
    p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.maxY - tr), radius: tr)
    p.addLine(to: CGPoint(x: r.maxX, y: r.minY + br))
    p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX - br, y: r.minY), radius: br)
    p.addLine(to: CGPoint(x: r.minX + bl, y: r.minY))
    p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.minY + bl), radius: bl)
    p.addLine(to: CGPoint(x: r.minX, y: r.maxY - tl))
    p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX + tl, y: r.maxY), radius: tl)
    p.closeSubpath()
    return p
}

func fill(_ ctx: CGContext, _ path: CGPath, colors: [NSColor], from: CGPoint, to: CGPoint) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: colors.map(\.cgColor) as CFArray, locations: nil)!
    ctx.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    draw(in: ctx)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func draw(in ctx: CGContext) {
    // macOS icon grid: 824pt rounded square centred on a 1024 canvas.
    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tile = CGPath(roundedRect: tileRect, cornerWidth: 186, cornerHeight: 186, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    ctx.addPath(tile)
    ctx.setFillColor(hex(0x1D2021).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tile)
    ctx.clip()
    fill(ctx, tile, colors: [hex(0x32302F), hex(0x1D2021)], from: CGPoint(x: 200, y: 924), to: CGPoint(x: 820, y: 100))

    // Warm bloom behind the overlap.
    let bloom = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                           colors: [hex(0xD65D0E, 0.16).cgColor, hex(0xD65D0E, 0).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(bloom, startCenter: CGPoint(x: 512, y: 500), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 500), endRadius: 380, options: [])

    // Two leaves: big radii on opposite corners, mirrored, overlapping in the middle.
    let w: CGFloat = 300, h: CGFloat = 440, big: CGFloat = 240, small: CGFloat = 36
    let left = leaf(CGRect(x: 512 - w + 70, y: 270, width: w, height: h), tl: big, tr: small, br: big, bl: small)
    let right = leaf(CGRect(x: 512 - 70, y: 314, width: w, height: h), tl: small, tr: big, br: small, bl: big)

    // Soft drop shadows.
    for path in [left, right] {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.addPath(path)
        ctx.setFillColor(hex(0x1D2021).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Left page: warm cream. Right page: muted stone. Both slightly translucent-looking via gradients.
    fill(ctx, left, colors: [hex(0xEBDBB2), hex(0xBDAE93)], from: CGPoint(x: 290, y: 710), to: CGPoint(x: 580, y: 270))
    fill(ctx, right, colors: [hex(0x665C54), hex(0x3C3836)], from: CGPoint(x: 740, y: 760), to: CGPoint(x: 440, y: 314))

    // Overlap: the third tone, a muted Gruvbox yellow → burnt orange.
    ctx.saveGState()
    ctx.addPath(left)
    ctx.clip()
    fill(ctx, right, colors: [hex(0xD79921), hex(0xD65D0E), hex(0xAF3A03)],
         from: CGPoint(x: 512, y: 760), to: CGPoint(x: 512, y: 300))
    ctx.restoreGState()

    // Fine highlight along the leaves' top edges.
    for path in [left, right] {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let sheen = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                               colors: [NSColor.white.withAlphaComponent(0.14).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                               locations: [0, 1])!
        ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 760), end: CGPoint(x: 512, y: 600), options: [])
        ctx.restoreGState()
    }

    // Subtle top light on the tile.
    let top = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                         colors: [NSColor.white.withAlphaComponent(0.08).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                         locations: [0, 1])!
    ctx.drawLinearGradient(top, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 700), options: [])
    ctx.restoreGState()

    // Hairline border.
    ctx.addPath(tile)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.08).cgColor)
    ctx.setLineWidth(3)
    ctx.strokePath()
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("DocShelf-\(UUID().uuidString).iconset")
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(size: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(size: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try fm.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
try render(size: 1024).write(to: output.deletingPathExtension().appendingPathExtension("png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
try? fm.removeItem(at: iconset)
print(iconutil.terminationStatus == 0 ? "Wrote \(output.path)" : "iconutil failed")
