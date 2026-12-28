import AppKit
import ScreenCaptureKit
import AVFoundation

struct Region {
    let displayID: CGDirectDisplayID
    let area: CGRect // Display-local points with a top-left origin

    @MainActor init?(screen: NSScreen, rect: CGRect? = nil) {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        displayID = id.uint32Value
        area = rect ?? CGRect(origin: .zero, size: screen.frame.size)
    }

    func source(video: Bool = false) async throws -> (SCContentFilter, SCStreamConfiguration) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }),
              CGRect(x: 0, y: 0, width: display.width, height: display.height).contains(area) else {
            throw ShotError.fail("The display changed. Select your area again.")
        }
        let ownApp = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
        let settings = SCStreamConfiguration()
        settings.sourceRect = area
        let native = CGFloat(filter.pointPixelScale)
        let scale = video ? min(native, 3840 / max(area.width, area.height), 2160 / min(area.width, area.height)) : native
        settings.width = Int((area.width * scale).rounded())
        settings.height = Int((area.height * scale).rounded())
        settings.showsCursor = video
        if video {
            settings.width -= settings.width % 2
            settings.height -= settings.height % 2
            settings.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        }
        return (filter, settings)
    }

    func screenshot() async throws -> CGImage {
        let (filter, config) = try await source()
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

@MainActor
final class Picker {
    private var windows: [NSWindow] = []
    private var completion: ((Region?) -> Void)?
    private var keys: Any?

    func select(_ message: String, completion: @escaping (Region?) -> Void) {
        self.completion = completion
        NSApp.activate(ignoringOtherApps: true)
        for screen in NSScreen.screens {
            let panel = KeyPanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            panel.setFrame(screen.frame, display: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = .screenSaver
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let mask = Shade(frame: CGRect(origin: .zero, size: screen.frame.size))
            mask.message = message
            mask.done = { [weak self] rect in
                self?.end(rect.flatMap { Region(screen: screen, rect: $0) })
            }
            panel.contentView = mask
            panel.orderFrontRegardless()
            windows.append(panel)
        }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.end(nil); return nil }
            return event
        }
        windows.first?.makeKey()
        if windows.isEmpty { end(nil) }
    }

    func end(_ region: Region?) {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        windows.forEach { $0.close() }
        windows.removeAll()
        let action = completion
        completion = nil
        action?(region)
    }
}

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class Shade: NSView {
    var message = ""
    var done: ((CGRect?) -> Void)?
    private var anchor: CGPoint?
    private var box: CGRect = .zero
    override var isFlipped: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        anchor = convert(event.locationInWindow, from: nil)
        box = .zero
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = anchor else { return }
        let end = convert(event.locationInWindow, from: nil)
        box = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
            .standardized.integral.intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        if box.width >= 16 && box.height >= 16 { done?(box) }
        else { anchor = nil; box = .zero; needsDisplay = true; NSSound.beep() }
    }
    override func rightMouseDown(with event: NSEvent) { done?(nil) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.29).setFill()
        bounds.fill()
        if !box.isEmpty {
            NSColor.clear.setFill()
            box.fill(using: .copy)
            NSColor.white.setStroke()
            NSBezierPath(rect: box.insetBy(dx: -0.5, dy: -0.5)).stroke()
        }
        let hint = box.isEmpty ? message + "    ·    Esc to cancel" : "\(Int(box.width)) × \(Int(box.height))"
        let text = NSAttributedString(string: hint, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white
        ])
        let size = text.size()
        let top = box.isEmpty ? 72.0 : min(bounds.height - 42, box.maxY + 12)
        let left = box.isEmpty ? bounds.midX - size.width / 2 : min(box.minX + 10, bounds.width - size.width - 24)
        let label = CGRect(x: left, y: top + 8, width: size.width, height: size.height)
        NSColor.black.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: label.insetBy(dx: -10, dy: -7), xRadius: 9, yRadius: 9).fill()
        text.draw(in: label)
    }
}

actor Scroller {
    private var strip: Strip?
    private var finish = false
    func stop() { finish = true }

    func run(_ region: Region, progress: @escaping @Sendable (String) -> Void) async throws -> CGImage? {
        let (filter, config) = try await region.source()
        guard config.width >= 64, config.height >= 64 else {
            throw ShotError.fail("Choose a larger scrolling region.")
        }
        let deadline = Date().addingTimeInterval(120)
        while !finish && Date() < deadline {
            try Task.checkCancellation()
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            try Task.checkCancellation()
            let frame = try Pixels(image)
            if strip == nil { strip = Strip(frame) }
            do {
                let moved = try strip?.add(frame) ?? 0
                progress(moved < 0 ? "No match. Scroll back slowly." :
                         "Scroll down  ·  \(strip?.result.height ?? 0) px")
            } catch {
                progress(error.localizedDescription)
                break
            }
            try await Task.sleep(nanoseconds: 165_000_000)
        }
        return try strip?.result.image()
    }
}

@MainActor
final class Recorder: NSObject, SCRecordingOutputDelegate, SCStreamDelegate {
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var complete: ((Result<URL, Error>) -> Void)?
    private var destination: URL?
    private var phase = RecordingPhase.starting

    func start(_ region: Region, at destination: URL, audio: Bool,
               completion: @escaping (Result<URL, Error>) -> Void) async {
        complete = completion
        self.destination = destination
        do {
            let (filter, config) = try await region.source(video: true)
            config.capturesAudio = audio
            config.excludesCurrentProcessAudio = true
            let writer = SCRecordingOutputConfiguration()
            writer.outputURL = destination
            writer.outputFileType = .mp4
            writer.videoCodecType = .h264
            let recording = SCRecordingOutput(configuration: writer, delegate: self)
            let capture = SCStream(filter: filter, configuration: config, delegate: self)
            output = recording
            stream = capture
            try capture.addRecordingOutput(recording)
            try await capture.startCapture()
            if phase.didStart() { stopStream() }
        } catch { end(.failure(error)) }
    }

    func stop() {
        if phase.requestStop() { stopStream() }
    }

    private func stopStream() {
        Task {
            guard phase == .stopping, let stream else { return }
            do { try await stream.stopCapture() }
            catch { end(.failure(error)) }
        }
    }

    private func end(_ result: Result<URL, Error>) {
        guard phase.finish() else { return }
        let finish = complete
        complete = nil
        stream = nil
        output = nil
        finish?(result)
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in if let url = self.destination { self.end(.success(url)) } }
    }
    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in self.end(.failure(error)) }
    }
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in self.end(.failure(error)) }
    }
}
