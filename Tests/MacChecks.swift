import AppKit
import AVFoundation
import CoreImage
import CoreText

// Exercise the real AppKit views with a generated fixture. The action handler is
// local to the test so nothing is placed on the clipboard or sent to other apps.
@MainActor @main
enum MacChecks {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DispatchQueue.main.async {
            Task { @MainActor in
                do {
                    if CommandLine.arguments.contains("--fixture") {
                        try await displayFixture()
                    } else {
                        let image = sample()
                        try checkWindows(image)
                        try await checkScreen()
                        try await checkVision(image)
                    }
                    exit(0)
                } catch {
                    print("FAIL   \(error.localizedDescription)")
                    exit(1)
                }
            }
        }
        app.run()
    }

    static func sample() -> CGImage {
        let ctx = CGContext(data: nil, width: 1200, height: 360, bitsPerComponent: 8,
                            bytesPerRow: 4800, space: Pixels.colorSpace, bitmapInfo: Pixels.info)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 360))
        let title = NSAttributedString(string: "Capture test 4281", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 74), .foregroundColor: NSColor.black
        ])
        ctx.textPosition = CGPoint(x: 52, y: 150)
        CTLineDraw(CTLineCreateWithAttributedString(title), ctx)
        let qr = CIFilter(name: "CIQRCodeGenerator", parameters: [
            "inputMessage": Data("DIRTYSHOT-QR".utf8), "inputCorrectionLevel": "M"
        ])!.outputImage!
        let cg = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(qr, from: qr.extent)!
        ctx.interpolationQuality = .none
        ctx.draw(cg, in: CGRect(x: 850, y: 48, width: cg.width * 10, height: cg.height * 10))
        return ctx.makeImage()!
    }

    static func checkWindows(_ image: CGImage) throws {
        var hits: [PreviewAction] = []
        let preview = Preview(image) { hits.append($0) }
        let buttons = preview.panel.contentView!.subviews.compactMap { $0 as? IconButton }
        precondition(preview.panel.isVisible && buttons.count == 7)
        for button in buttons { button.performClick(nil) }
        precondition(hits == [.copy, .save, .edit, .ocr, .pin, .forget, .dismiss])
        preview.close()
        let pin = pinnedPanel(image)
        precondition(pin.isVisible && pin.level == .floating)
        pin.close()
        print("PASS   seven preview actions and floating pin")

        var exported: CGImage?
        var closed = false
        let editor = Editor(image: image, complete: { exported = $0 }, finished: { closed = true })
        editor.showWindow(nil)
        let root = editor.window!.contentView!
        root.layoutSubtreeIfNeeded()
        let canvas = root.subviews.compactMap { $0 as? MarkupCanvas }.first!
        let toolbar = root.subviews.compactMap { $0 as? NSStackView }.first!
        let picker = toolbar.arrangedSubviews.compactMap { $0 as? NSSegmentedControl }.first!
        precondition(picker.segmentCount == Tool.allCases.count && canvas.bounds.width > 0)
        picker.selectedSegment = Tool.allCases.firstIndex(of: .redact)!
        picker.sendAction(picker.action, to: picker.target)
        precondition(canvas.tool == .redact)
        func mouse(_ kind: NSEvent.EventType, _ offset: CGFloat) -> NSEvent {
            let point = NSPoint(x: canvas.bounds.midX + offset, y: canvas.bounds.midY + offset)
            return NSEvent.mouseEvent(with: kind, location: canvas.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: editor.window!.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        canvas.mouseDown(with: mouse(.leftMouseDown, -24))
        canvas.mouseDragged(with: mouse(.leftMouseDragged, 24))
        canvas.mouseUp(with: mouse(.leftMouseUp, 24))
        precondition(canvas.edits.marks.count == 1)
        canvas.undoMark()
        precondition(canvas.edits.marks.isEmpty)
        canvas.redoMark()
        precondition(canvas.edits.marks.count == 1)
        let buttonsInBar = toolbar.arrangedSubviews.compactMap { $0 as? NSButton }
        buttonsInBar.first { $0.title == "Done" }!.performClick(nil)
        guard let exported, closed else { throw ShotError.fail("Editor did not finish") }
        let pixels = try Pixels(exported)
        let i = (pixels.height / 2 * pixels.width + pixels.width / 2) * 4
        precondition(Array(pixels.bytes[i..<i+4]) == [14, 15, 18, 255])
        print("PASS   editor selection, draw, undo, redo and flattened output")
    }

    static func checkVision(_ image: CGImage) async throws {
        let words = try await Task.detached { try image.text() }.value
        guard words.contains("4281") else { throw ShotError.fail("Vision missed the sample number") }
        print("PASS   Vision OCR reads the synthetic number")
        guard words.contains("DIRTYSHOT-QR") else { throw ShotError.fail("Vision missed the sample QR code") }
        print("PASS   Vision reads the synthetic QR payload")
    }

    // The app excludes its own windows. Draw a changing test pattern in a
    // second process on a disposable GitHub-hosted runner. Never request access.
    static func displayFixture() async throws {
        let screen = NSScreen.screens[0].frame
        let box = NSRect(x: screen.midX - 222, y: screen.midY - 166, width: 444, height: 332)
        let window = NSWindow(contentRect: box, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .floating
        window.orderFrontRegardless()
        let folder = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let pattern = RowPattern(frame: NSRect(origin: .zero, size: box.size))
        for i in 0..<300 {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("pattern").path) {
                if window.contentView !== pattern { window.contentView = pattern }
                pattern.offset = FileManager.default.fileExists(atPath: folder.appendingPathComponent("scroll").path) ? 72 : 0
                pattern.needsDisplay = true
            } else {
                window.backgroundColor = i % 4 < 2 ? .red : .blue
                if i % 6 == 0 { NSSound.beep() }
            }
            window.display()
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    static func checkScreen() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
              CGPreflightScreenCaptureAccess() else {
            print("SKIP   live screen and video need a hosted Mac with preauthorized capture")
            return
        }
        let helper = Process()
        helper.executableURL = Bundle.main.executableURL
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        helper.arguments = ["--fixture", folder.path]
        try helper.run()
        defer { if helper.isRunning { helper.terminate() } }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let screen = NSScreen.screens[0]
        let area = CGRect(x: screen.frame.width / 2 - 160, y: screen.frame.height / 2 - 100,
                          width: 320, height: 200)
        let region = Region(screen: screen, rect: area)!
        let pixels = try Pixels(await region.screenshot())
        let r = pixels.bytes[0], g = pixels.bytes[1], b = pixels.bytes[2]
        guard max(r, b) > 175 && g < 135 && min(r, b) < 155 && pixels.width * 5 == pixels.height * 8
        else { throw ShotError.fail("Unexpected sample region") }
        print("PASS   ScreenCaptureKit captured a test pattern")
        try await checkVideo(region, folder: folder, sound: false)
        try await checkVideo(region, folder: folder, sound: true)
        try await checkScroll(region, folder: folder)
    }

    static func checkVideo(_ region: Region, folder: URL, sound: Bool) async throws {
        let url = folder.appendingPathComponent(UUID().uuidString + ".mp4")
        let recorder = Recorder()
        var result: Result<URL, Error>?
        await recorder.start(region, at: url, audio: sound) { result = $0 }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        recorder.stop()
        recorder.stop()
        for _ in 0..<100 where result == nil { try await Task.sleep(nanoseconds: 100_000_000) }
        guard let result else { throw ShotError.fail("MP4 recording timed out") }
        let movie = AVURLAsset(url: try result.get())
        let duration = try await movie.load(.duration)
        let video = try await movie.loadTracks(withMediaType: .video)
        let audio = try await movie.loadTracks(withMediaType: .audio)
        guard duration.seconds > 0, video.count == 1, audio.count == (sound ? 1 : 0)
        else { throw ShotError.fail("Unexpected MP4 duration or track count for system audio \(sound)") }
        let reader = AVAssetImageGenerator(asset: movie)
        let (frame, _) = try await reader.image(at: .zero)
        let pixels = try Pixels(frame)
        guard max(pixels.bytes[0], pixels.bytes[2]) > 155 && pixels.bytes[1] < 135
        else { throw ShotError.fail("The recorded movie did not decode to the sample colors") }
        print("PASS   decoded MP4 test pattern and verified \(audio.count) system audio tracks")
    }

    static func checkScroll(_ region: Region, folder: URL) async throws {
        let start = folder.appendingPathComponent("pattern")
        let scroll = folder.appendingPathComponent("scroll")
        try Data().write(to: start)
        try await Task.sleep(nanoseconds: 600_000_000)
        let first = try Pixels(await region.screenshot())
        let scroller = Scroller()
        let timeout = Task {
            try await Task.sleep(nanoseconds: 4_000_000_000)
            await scroller.stop()
        }
        defer { timeout.cancel() }
        let image = try await scroller.run(region) { _ in
            if !FileManager.default.fileExists(atPath: scroll.path) { try? Data().write(to: scroll) }
        }
        guard let image else { throw ShotError.fail("Empty scrolling capture") }
        let second = try Pixels(await region.screenshot())
        let result = try Pixels(image)
        let delta = first.height * 72 / 200
        guard result.height == first.height + delta,
              result.bytes == first.bytes + second.bytes.suffix(delta * first.width * 4)
        else { throw ShotError.fail("Scrolling capture lost or repeated rows") }
        print("PASS   real scrolling capture matches every expected pixel across the seam")
    }
}

// Nonperiodic rows make a repeated or skipped line detectable at either scale.
final class RowPattern: NSView {
    var offset = 0
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        for y in 0..<Int(bounds.height) {
            let row = y + offset
            let value = (row * row * 13 + row * 71) % 251
            NSColor(white: CGFloat(value)/250, alpha: 1).setFill()
            NSRect(x: 0, y: CGFloat(y), width: bounds.width, height: 1).fill()
        }
    }
}
