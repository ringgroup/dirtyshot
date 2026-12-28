import AppKit

enum Tool: String, CaseIterable {
    case arrow = "Arrow", outline = "Box", pen = "Draw", highlight = "Highlight"
    case step = "Number", text = "Text", redact = "Redact", crop = "Crop"
    var symbol: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .outline: return "rectangle"
        case .pen: return "pencil.tip"
        case .highlight: return "highlighter"
        case .step: return "1.circle"
        case .text: return "textformat"
        case .redact: return "rectangle.fill"
        case .crop: return "crop"
        }
    }
}

struct Mark {
    let tool: Tool
    let color: NSColor
    var points: [CGPoint]
    var label = ""
    var box: CGRect {
        guard let a = points.first, let b = points.last else { return .zero }
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized
    }

    // View and export share this renderer. All coordinates are top-left pixel coordinates.
    func draw(_ ctx: CGContext, weight: CGFloat) {
        guard let a = points.first, let b = points.last else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.setLineWidth(weight)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        switch tool {
        case .pen:
            ctx.addLines(between: points)
            ctx.strokePath()
        case .outline:
            ctx.stroke(box)
        case .arrow:
            let angle = atan2(b.y - a.y, b.x - a.x)
            let length = min(weight * 5, hypot(b.y - a.y, b.x - a.x) * 0.55)
            func tip(_ n: CGFloat) -> CGPoint {
                CGPoint(x: b.x - cos(angle + n) * length, y: b.y - sin(angle + n) * length)
            }
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.move(to: tip(-0.54))
            ctx.addLine(to: b)
            ctx.addLine(to: tip(0.54))
            ctx.strokePath()
        case .highlight:
            ctx.setAlpha(0.36)
            ctx.fill(box)
        case .redact:
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fill(box.integral)
        case .crop:
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineDash(phase: 0, lengths: [weight * 2, weight])
            ctx.stroke(box)
        case .text, .step:
            let isStep = tool == .step
            let size = max(16, weight * (isStep ? 4.0 : 5.0))
            let title = NSAttributedString(string: label, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .bold),
                .foregroundColor: isStep ? NSColor.white : color
            ])
            let dims = title.size()
            let origin = isStep ? CGPoint(x: a.x - dims.width / 2, y: a.y - dims.height / 2) : a
            if isStep {
                let radius = max(size * 0.83, dims.width * 0.63)
                ctx.fillEllipse(in: CGRect(x: a.x - radius, y: a.y - radius, width: radius * 2, height: radius * 2))
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            title.draw(at: origin)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

struct Edits {
    let image: CGImage
    var marks: [Mark] = []
    var weight: CGFloat { max(3, min(14, CGFloat(min(image.width, image.height)) / 160)) }
    var visible: CGRect {
        marks.last(where: { $0.tool == .crop })?.box.integral ??
        CGRect(origin: .zero, size: image.dimensions)
    }

    func output() throws -> CGImage {
        let size = image.dimensions
        guard image.width <= Pixels.maxPixels / image.height,
              let ctx = CGContext(data: nil, width: image.width, height: image.height,
                                  bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                  space: Pixels.colorSpace, bitmapInfo: Pixels.info) else {
            throw ShotError.fail("This image is too large to edit.")
        }
        ctx.draw(image, in: CGRect(origin: .zero, size: size))
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        for mark in marks where mark.tool != .redact && mark.tool != .crop {
            mark.draw(ctx, weight: weight)
        }
        guard let rendered = ctx.makeImage() else { throw ShotError.fail("Unable to render changes.") }
        var final = rendered
        let covers = marks.filter { $0.tool == .redact }
        if !covers.isEmpty {
            var pixels = try Pixels(rendered)
            for mark in covers { try pixels.cover(mark.box) }
            final = try pixels.image()
        }
        guard let cropped = final.cropping(to: visible) else { throw ShotError.fail("Invalid crop.") }
        return cropped
    }
}

final class MarkupCanvas: NSView {
    var edits: Edits
    var tool: Tool = .arrow
    var color = NSColor(srgbRed: 1, green: 0.26, blue: 0.13, alpha: 1)
    private var current: Mark?
    private var redoStack: [Mark] = []
    var changed: (() -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(image: CGImage) { edits = Edits(image: image); super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }

    private var fitted: CGRect {
        let visible = edits.visible
        let scale = max(0.001, min((bounds.width - 56) / visible.width, (bounds.height - 56) / visible.height))
        let w = visible.width * scale, h = visible.height * scale
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }
    override func resetCursorRects() { addCursorRect(fitted, cursor: tool == .text ? .iBeam : .crosshair) }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let vis = edits.visible, dest = fitted, factor = dest.width / vis.width
        NSColor(white: 0.08, alpha: 1).setFill()
        bounds.fill()
        ctx.saveGState()
        ctx.clip(to: dest)
        ctx.translateBy(x: dest.minX, y: dest.minY)
        ctx.scaleBy(x: factor, y: factor)
        ctx.translateBy(x: -vis.minX, y: -vis.minY)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(edits.image.height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(edits.image, in: CGRect(origin: .zero, size: edits.image.dimensions))
        ctx.restoreGState()
        for mark in edits.marks where mark.tool != .crop && mark.tool != .redact { mark.draw(ctx, weight: edits.weight) }
        current?.draw(ctx, weight: edits.weight)
        for mark in edits.marks where mark.tool == .redact { mark.draw(ctx, weight: edits.weight) }
        ctx.restoreGState()
    }
    func undoMark() {
        if let last = edits.marks.popLast() { redoStack.append(last); update() }
    }
    func redoMark() {
        if let next = redoStack.popLast() { edits.marks.append(next); update() }
    }
    private func update() {
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        changed?()
    }
    private func position(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        let r = fitted, v = edits.visible
        return CGPoint(x: v.minX + min(1, max(0, (p.x-r.minX)/r.width))*v.width,
                       y: v.minY + min(1, max(0, (p.y-r.minY)/r.height))*v.height)
    }
    override func mouseDown(with event: NSEvent) {
        guard fitted.contains(convert(event.locationInWindow, from: nil)) else { return }
        let a = position(event)
        current = Mark(tool: tool, color: color, points: [a])
        if tool == .step {
            current?.label = String(1 + edits.marks.filter { $0.tool == .step }.count)
            commit()
        } else if tool == .text {
            let alert = NSAlert()
            alert.messageText = "Add text"
            alert.addButton(withTitle: "Add")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            if alert.runModal() == .alertFirstButtonReturn && !field.stringValue.isEmpty {
                current?.label = field.stringValue
                commit()
            }
            current = nil
        }
    }
    override func mouseDragged(with event: NSEvent) {
        guard var mark = current, let a = mark.points.first else { return }
        let p = position(event)
        if mark.tool == .pen { mark.points.append(p) } else { mark.points = [a, p] }
        current = mark
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        guard let mark = current else { return }
        if mark.tool == .pen || mark.tool == .arrow || min(mark.box.width, mark.box.height) >= 2 { commit() }
        else { current = nil; needsDisplay = true }
    }
    private func commit() {
        if let mark = current { edits.marks.append(mark); redoStack.removeAll() }
        current = nil
        update()
    }
}

final class Editor: NSWindowController, NSWindowDelegate {
    private let canvas: MarkupCanvas
    private let label = NSTextField(labelWithString: "")
    private let complete: (CGImage) -> Void
    private let finished: () -> Void
    init(image: CGImage, complete: @escaping (CGImage) -> Void, finished: @escaping () -> Void) {
        canvas = MarkupCanvas(image: image)
        self.complete = complete
        self.finished = finished
        let win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 980, height: 680),
                           styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init(window: win)
        win.title = "DirtyShot    /    Markup"
        win.appearance = NSAppearance(named: .darkAqua)
        win.minSize = CGSize(width: 720, height: 380)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.center()
        let tools = NSSegmentedControl(images: Tool.allCases.map {
            NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.rawValue) ?? NSImage()
        }, trackingMode: .selectOne, target: self, action: #selector(changed(_:)))
        for (i, item) in Tool.allCases.enumerated() { tools.setToolTip(item.rawValue, forSegment: i) }
        tools.selectedSegment = 0
        let undo = NSButton(image: NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: "Undo")!,
                            target: self, action: #selector(undoAction))
        let redo = NSButton(image: NSImage(systemSymbolName: "arrow.uturn.forward", accessibilityDescription: "Redo")!,
                            target: self, action: #selector(redoAction))
        undo.keyEquivalent = "z"; undo.keyEquivalentModifierMask = .command
        redo.keyEquivalent = "z"; redo.keyEquivalentModifierMask = [.command, .shift]
        let done = NSButton(title: "Done", target: self, action: #selector(apply))
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        done.bezelColor = canvas.color
        let color = NSColorWell()
        color.color = canvas.color
        color.target = self
        color.action = #selector(pickedColor(_:))
        color.colorWellStyle = .minimal
        label.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        label.textColor = .secondaryLabelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let bar = NSStackView(views: [tools, color, undo, redo, spacer, label, done])
        bar.spacing = 10
        guard let content = win.contentView else { return }
        for child in [bar, canvas] as [NSView] { child.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(child) }
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            bar.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            bar.heightAnchor.constraint(equalToConstant: 38),
            color.widthAnchor.constraint(equalToConstant: 28), color.heightAnchor.constraint(equalToConstant: 24),
            canvas.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10),
            canvas.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
        canvas.changed = { [weak self] in self?.refresh() }
        refresh()
    }
    required init?(coder: NSCoder) { nil }
    private func refresh() {
        let size = canvas.edits.visible.size
        label.stringValue = "\(canvas.tool.rawValue)  ·  \(Int(size.width)) × \(Int(size.height))"
    }
    @objc private func changed(_ sender: NSSegmentedControl) {
        guard Tool.allCases.indices.contains(sender.selectedSegment) else { return }
        canvas.tool = Tool.allCases[sender.selectedSegment]
        window?.invalidateCursorRects(for: canvas)
        refresh()
    }
    @objc private func undoAction() { canvas.undoMark() }
    @objc private func redoAction() { canvas.redoMark() }
    @objc private func pickedColor(_ sender: NSColorWell) { canvas.color = sender.color }
    @objc private func apply() {
        do { let output = try canvas.edits.output(); complete(output); close() }
        catch { NSAlert(error: error).runModal() }
    }
    func windowWillClose(_ notification: Notification) { finished() }
}
