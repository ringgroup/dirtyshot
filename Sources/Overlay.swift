import AppKit
import UniformTypeIdentifiers

extension NSColor {
    static let ember = NSColor(srgbRed: 1, green: 0.32, blue: 0.12, alpha: 1)
}

@MainActor
func symbol(_ name: String, _ label: String) -> NSImage {
    NSImage(systemSymbolName: name, accessibilityDescription: label) ??
        NSImage(systemSymbolName: "circle", accessibilityDescription: label)!
}

@MainActor
func blackPanel(_ size: CGSize, radius: CGFloat = 17) -> NSPanel {
    let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    panel.level = .floating
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hidesOnDeactivate = false
    panel.hasShadow = true
    panel.isMovableByWindowBackground = true
    panel.isReleasedWhenClosed = false
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    let shell = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
    shell.material = .hudWindow
    shell.state = .active
    shell.wantsLayer = true
    shell.layer?.cornerRadius = radius
    shell.layer?.cornerCurve = .continuous
    shell.layer?.masksToBounds = true
    shell.layer?.borderWidth = 1
    shell.layer?.borderColor = NSColor.white.withAlphaComponent(0.17).cgColor
    panel.contentView = shell
    return panel
}

@MainActor
func place(_ panel: NSPanel, on screen: NSScreen? = nil, centered: Bool = false) {
    guard let screen = screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
    let rect = screen.visibleFrame
    let x = centered ? rect.midX - panel.frame.width / 2 : rect.maxX - panel.frame.width - 24
    panel.setFrameOrigin(CGPoint(x: x, y: rect.minY + 24))
    panel.orderFrontRegardless()
}

final class IconButton: NSButton {
    var clicked: () -> Void = {}
    init(_ icon: String, _ help: String, x: CGFloat, y: CGFloat, action: @escaping () -> Void) {
        super.init(frame: CGRect(x: x, y: y, width: 34, height: 32))
        isBordered = false
        title = ""
        image = symbol(icon, help)
        imagePosition = .imageOnly
        contentTintColor = .white
        toolTip = help
        setAccessibilityLabel(help)
        target = self
        self.action = #selector(tapped)
        clicked = action
        wantsLayer = true
        layer?.cornerRadius = 8
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    @objc private func tapped() { clicked() }
    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
    }
    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = nil }
    required init?(coder: NSCoder) { nil }
}

final class DragView: NSImageView, NSDraggingSource {
    var start: (() -> Void)?
    var end: (() -> Void)?
    var activate: (() -> Void)?
    private var down: CGPoint?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { activate?(); return }
        down = event.locationInWindow
    }
    override func mouseDragged(with event: NSEvent) {
        guard let down, hypot(down.x-event.locationInWindow.x, down.y-event.locationInWindow.y) > 3,
              let image else { return }
        self.down = nil
        start?()
        let item = NSDraggingItem(pasteboardWriter: image)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { end?() }
}

enum PreviewAction { case copy, save, edit, ocr, pin, forget, dismiss }

@MainActor
final class Preview: NSObject {
    let panel: NSPanel
    private var expiry: Timer?
    private var dragging = false
    private var hovering = false
    let action: (PreviewAction) -> Void

    init(_ image: CGImage, action: @escaping (PreviewAction) -> Void) {
        self.action = action
        let h = max(96.0, min(194.0, 296.0 * CGFloat(image.height) / CGFloat(image.width)))
        panel = blackPanel(CGSize(width: 320, height: h+88))
        super.init()
        guard let shell = panel.contentView else { return }
        shell.addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
        let label = NSTextField(labelWithString: "\(image.width) × \(image.height)    PNG")
        label.frame = CGRect(x: 17, y: h+60, width: 252, height: 17)
        label.textColor = .secondaryLabelColor
        label.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        shell.addSubview(label)
        let drag = DragView(frame: CGRect(x: 12, y: 48, width: 296, height: h))
        drag.image = image.cocoa
        drag.imageScaling = .scaleProportionallyUpOrDown
        drag.wantsLayer = true
        drag.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.26).cgColor
        drag.layer?.cornerRadius = 8
        drag.layer?.masksToBounds = true
        drag.toolTip = "Drag into another app or double-click to edit"
        drag.start = { [weak self] in self?.dragging = true; self?.pause() }
        drag.end = { [weak self] in self?.dragging = false; self?.resume() }
        drag.activate = { action(.edit) }
        shell.addSubview(drag)
        let items: [(String,String,PreviewAction)] = [
            ("doc.on.doc", "Copy image", .copy), ("square.and.arrow.down", "Save PNG", .save),
            ("pencil.tip", "Edit", .edit), ("text.viewfinder", "Copy text and codes", .ocr),
            ("pin", "Pin above windows", .pin), ("trash", "Remove from recent shots", .forget)
        ]
        for (i, item) in items.enumerated() {
            let b = IconButton(item.0, item.1, x: 14+CGFloat(i)*51.5, y: 8) { action(item.2) }
            if i == 0 { b.contentTintColor = .ember }
            shell.addSubview(b)
        }
        shell.addSubview(IconButton("xmark", "Dismiss", x: 278, y: h+51) { action(.dismiss) })
        place(panel)
        resume()
    }
    @objc func mouseEntered(with event: NSEvent) { hovering = true; pause() }
    @objc func mouseExited(with event: NSEvent) { hovering = false; resume() }
    func pause() { expiry?.invalidate(); expiry = nil }
    func resume() {
        pause()
        if dragging || hovering { return }
        expiry = Timer.scheduledTimer(withTimeInterval: 9, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.action(.dismiss) }
        }
    }
    func close() { pause(); panel.close() }
}

@MainActor
func pinnedPanel(_ image: CGImage) -> NSPanel {
    let maxSize = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1200, height: 800)
    let scale = min(1, maxSize.width * 0.55 / CGFloat(image.width), maxSize.height * 0.62 / CGFloat(image.height))
    let size = CGSize(width: max(170, CGFloat(image.width) * scale), height: max(100, CGFloat(image.height) * scale))
    let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                        styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
    panel.title = "DirtyShot  ·  Pinned"
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.isMovableByWindowBackground = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentMinSize = CGSize(width: 120, height: 60)
    let view = NSImageView(frame: CGRect(origin: .zero, size: size))
    view.imageScaling = .scaleProportionallyUpOrDown
    view.image = image.cocoa
    panel.contentView = view
    panel.center()
    panel.orderFrontRegardless()
    return panel
}
