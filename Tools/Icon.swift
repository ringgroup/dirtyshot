import AppKit

// The same two framing corners appear on the web and in the Mac icon.
let base = URL(fileURLWithPath: ".build/DirtyShot.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
for side in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = side * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let g = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = g
        let c = g.cgContext
        c.scaleBy(x: CGFloat(n)/1024, y: CGFloat(n)/1024)
        let shape = NSBezierPath(roundedRect: NSRect(x: 84, y: 84, width: 856, height: 856), xRadius: 194, yRadius: 194)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -15), blur: 24, color: NSColor.black.withAlphaComponent(0.36).cgColor)
        NSColor.black.setFill()
        shape.fill()
        c.restoreGState()
        NSGradient(starting: NSColor(white: 0.24, alpha: 1), ending: NSColor(white: 0.025, alpha: 1))!.draw(in: shape, angle: -90)
        NSColor.white.withAlphaComponent(0.16).setStroke()
        shape.lineWidth = 7
        shape.stroke()
        c.setLineCap(.round)
        c.setLineWidth(68)
        c.setStrokeColor(NSColor.white.cgColor)
        for _ in 0..<2 {
            c.move(to: CGPoint(x: 236, y: 605))
            c.addLine(to: CGPoint(x: 236, y: 720))
            c.addQuadCurve(to: CGPoint(x: 304, y: 788), control: CGPoint(x: 236, y: 788))
            c.addLine(to: CGPoint(x: 419, y: 788))
            c.strokePath()
            c.translateBy(x: 1024, y: 1024)
            c.rotate(by: .pi)
        }
        c.setFillColor(NSColor(srgbRed: 1, green: 0.305, blue: 0.095, alpha: 1).cgColor)
        c.fillEllipse(in: CGRect(x: 363, y: 363, width: 298, height: 298))
        NSGraphicsContext.restoreGraphicsState()
        let filename = "icon_\(side)x\(side)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: base.appendingPathComponent(filename))
    }
}

// Assemble the PNG representations directly so packaging works in headless builds.
func field(_ length: Int) -> Data {
    var n = UInt32(length).bigEndian
    return withUnsafeBytes(of: &n) { Data($0) }
}
let icons = [("icp4", "16x16"), ("ic11", "16x16@2x"), ("icp5", "32x32"),
             ("ic12", "32x32@2x"), ("ic07", "128x128"), ("ic13", "128x128@2x"),
             ("ic08", "256x256"), ("ic14", "256x256@2x"), ("ic09", "512x512"),
             ("ic10", "512x512@2x")]
var payload = Data()
for (key, suffix) in icons {
    let file = base.appendingPathComponent("icon_" + suffix + ".png")
    let image = try Data(contentsOf: file)
    payload.append(Data(key.utf8))
    payload.append(field(image.count + 8))
    payload.append(image)
}
let output = Data("icns".utf8) + field(payload.count + 8) + payload
try output.write(to: base.deletingLastPathComponent().appendingPathComponent("DirtyShot.icns"))
