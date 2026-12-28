import AppKit

/// The website's 40-unit mark in an unflipped AppKit coordinate space.
/// Share one drawing between the Dock icon and the monochrome menu template.
enum DirtyShotBrand {
    static func draw(in context: CGContext, frame: CGRect, template: Bool) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: frame.width / 40, y: -frame.height / 40)
        context.setStrokeColor(template ? NSColor.black.cgColor : NSColor.white.cgColor)
        context.setLineCap(.round)
        context.setLineWidth(template ? 4 : 3.4)
        context.move(to: CGPoint(x: 5, y: 15))
        context.addLine(to: CGPoint(x: 5, y: 7))
        context.addQuadCurve(to: CGPoint(x: 7, y: 5), control: CGPoint(x: 5, y: 5))
        context.addLine(to: CGPoint(x: 15, y: 5))
        context.move(to: CGPoint(x: 35, y: 25))
        context.addLine(to: CGPoint(x: 35, y: 33))
        context.addQuadCurve(to: CGPoint(x: 33, y: 35), control: CGPoint(x: 35, y: 35))
        context.addLine(to: CGPoint(x: 25, y: 35))
        context.strokePath()
        let orange = NSColor(srgbRed: 1, green: 89.0 / 255.0, blue: 40.0 / 255.0, alpha: 1)
        context.setFillColor(template ? NSColor.black.cgColor : orange.cgColor)
        context.fillEllipse(in: CGRect(x: 12.6, y: 12.6, width: 14.8, height: 14.8))
    }

    static func menuIcon() -> NSImage {
        let icon = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { frame in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: context, frame: frame, template: true)
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "DirtyShot"
        return icon
    }
}
