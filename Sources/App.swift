import AppKit
import Carbon
import UniformTypeIdentifiers

enum Mode: Int, CaseIterable {
    case text = 2, display, area, window, scroll, movie
    var title: String {
        switch self {
        case .area: return "Capture Area"
        case .display: return "Capture Display"
        case .window: return "Capture Window"
        case .text: return "Copy Text or QR Code"
        case .scroll: return "Scrolling Capture"
        case .movie: return "Record Area"
        }
    }
    var icon: String {
        switch self {
        case .area: return "viewfinder"
        case .display: return "display"
        case .window: return "macwindow"
        case .text: return "text.viewfinder"
        case .scroll: return "arrow.up.and.down.square"
        case .movie: return "record.circle"
        }
    }
}

@main
@MainActor
final class DirtyShot: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var hotKeys: [EventHotKeyRef] = []
    private var registered: Set<Mode> = []
    private var handlerReady = false
    private lazy var areaShortcut = AreaShortcut(handlerReady: { [weak self] in self?.handlerReady == true })
    private lazy var setup = ShortcutSetup(shortcut: areaShortcut)
    private let picker = Picker()
    private var recent = Recent()
    private var preview: Preview?
    private var pins: [NSPanel] = []
    private var editors: [UUID: Editor] = [:]
    private var busy = false
    private var previous: Region?
    private var scroll: Scroller?
    private var movie: Recorder?
    private var hud: NSPanel?
    private var lastScreen: NSScreen?
    private var systemAudio = false
    private var alertID = UUID()
    private var shouldQuit = false

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = DirtyShot()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let edit = NSMenu(title: "Edit")
        for (title, key, selector) in [("Cut","x","cut:"), ("Copy","c","copy:"), ("Paste","v","paste:"), ("Select All","a","selectAll:")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let bar = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "DirtyShot")
        bar.addItem(appItem)
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "About DirtyShot", action: #selector(about), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Area Shortcut…", action: #selector(openSetup), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide DirtyShot", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit DirtyShot", action: #selector(quit), keyEquivalent: "q").target = self
        let editItem = NSMenuItem()
        bar.addItem(editItem)
        editItem.submenu = edit
        NSApp.mainMenu = bar
        status.button?.image = DirtyShotBrand.menuIcon()
        status.button?.toolTip = "DirtyShot"
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        installShortcuts()
        if CommandLine.arguments.contains("--smoke-test") {
            precondition(NSApp.activationPolicy() == .regular)
            precondition(status.button?.image?.isTemplate == true)
            precondition(Bundle.main.url(forResource: "DirtyShot", withExtension: "icns") != nil)
            precondition(applicationDockMenu(NSApp)?.items.contains { $0.title == "Capture Area" } == true)
            menuNeedsUpdate(menu)
            precondition(menu.items.contains { $0.title == "Area Shortcut…" })
            precondition(menu.items.contains { $0.title == "Check Screen Recording…" })
            print("DirtyShot menu ready (\(menu.items.count) items)")
            NSApp.terminate(nil)
        } else if !UserDefaults.standard.bool(forKey: "shownWelcome") {
            UserDefaults.standard.set(true, forKey: "shownWelcome")
            DispatchQueue.main.async { self.status.button?.performClick(nil) }
        }
    }

    private func installShortcuts() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr, id.signature == 0x44534854 else {
                return OSStatus(eventNotHandledErr)
            }
            let code = id.id
            DispatchQueue.main.async {
                guard let app = NSApp.delegate as? DirtyShot else { return }
                if let key = AreaShortcut.Key(rawValue: code) {
                    if app.areaShortcut.accepts(key) { app.begin(.area) }
                } else if let mode = Mode(rawValue: Int(code)) {
                    app.begin(mode)
                }
            }
            return noErr
        }
        handlerReady = InstallEventHandler(GetApplicationEventTarget(), callback, 1, &type, nil, nil) == noErr
        areaShortcut.refresh()
        guard handlerReady else { return }
        let codes = [kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7]
        for mode in Mode.allCases where mode != .area {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x44534854, id: UInt32(mode.rawValue))
            let err = RegisterEventHotKey(UInt32(codes[mode.rawValue-2]), UInt32(cmdKey | optionKey), id,
                                          GetApplicationEventTarget(), 0, &ref)
            if err == noErr, let ref { hotKeys.append(ref); registered.insert(mode) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        areaShortcut.shutdown()
        for key in hotKeys { UnregisterEventHotKey(key) }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if handlerReady { areaShortcut.refresh() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if flag { return true }
        DispatchQueue.main.async { [weak self] in self?.status.button?.performClick(nil) }
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        populate(menu, dock: true)
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) { populate(menu, dock: false) }

    private func populate(_ menu: NSMenu, dock: Bool) {
        areaShortcut.refresh()
        menu.removeAllItems()
        func add(_ name: String, _ icon: String, _ selector: Selector, _ tag: Int = 0) -> NSMenuItem {
            let item = NSMenuItem(title: name, action: selector, keyEquivalent: "")
            item.target = self
            item.image = symbol(icon, name)
            item.tag = tag
            menu.addItem(item)
            return item
        }
        if !dock { menu.addItem(.sectionHeader(title: "DirtyShot")) }
        if scroll != nil || movie != nil {
            _ = add("Finish Capture", "stop.fill", #selector(stop))
        } else if busy {
            menu.addItem(.sectionHeader(title: "Capture in progress"))
        } else {
            for mode in [Mode.area, .window, .display, .text, .scroll, .movie] {
                let item = add(mode.title, mode.icon, #selector(capture(_:)), mode.rawValue)
                if mode == .area, let key = areaShortcut.active, areaShortcut.issue != .releaseFailed {
                    item.keyEquivalent = "4"
                    item.keyEquivalentModifierMask = key.modifiers
                } else if registered.contains(mode) {
                    item.keyEquivalent = "\(mode.rawValue)"
                    item.keyEquivalentModifierMask = [.option, .command]
                }
            }
            if previous != nil { _ = add("Capture Last Area", "arrow.clockwise", #selector(again)) }
            menu.addItem(.separator())
            _ = add("Open Image…", "folder", #selector(openFile))
            let icon = areaShortcut.issue == nil ? "keyboard" : "exclamationmark.triangle"
            _ = add("Area Shortcut…", icon, #selector(openSetup))
            _ = add("Check Screen Recording…", "checkmark.shield", #selector(checkScreenRecording))
            let audio = add("Include System Audio", "speaker.wave.2", #selector(toggleAudio))
            audio.state = systemAudio ? .on : .off
        }
        if !recent.images.isEmpty {
            let item = add("Recent Shots", "clock", #selector(noOp))
            let sub = NSMenu()
            for (i, image) in recent.images.enumerated() {
                let row = NSMenuItem(title: "  \(image.width) × \(image.height)", action: #selector(reopen(_:)), keyEquivalent: "")
                row.tag = i
                row.target = self
                let thumb = image.cocoa
                thumb.size = NSSize(width: 52, height: min(68, 52 * CGFloat(image.height) / CGFloat(image.width)))
                row.image = thumb
                sub.addItem(row)
            }
            sub.addItem(.separator())
            sub.addItem(withTitle: "Clear Recent Shots", action: #selector(clear), keyEquivalent: "").target = self
            item.submenu = sub
        }
        if !pins.isEmpty { _ = add("Close All Pins", "pin.slash", #selector(closePins)) }
        menu.addItem(.separator())
        if dock { return }
        _ = add("About DirtyShot", "info.circle", #selector(about))
        _ = add("Quit DirtyShot", "power", #selector(quit))
    }

    @objc private func openSetup() { setup.present() }
    @objc private func noOp() {}
    @objc private func capture(_ item: NSMenuItem) { if let mode = Mode(rawValue: item.tag) { begin(mode) } }
    @objc private func toggleAudio() { systemAudio.toggle() }
    @objc private func clear() { recent.clear(); dismiss() }
    @objc private func closePins() { let open = pins; open.forEach { $0.close() } }
    @objc private func reopen(_ item: NSMenuItem) {
        if recent.images.indices.contains(item.tag) { show(recent.images[item.tag], remember: false) }
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func about() {
        let alert = NSAlert()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        alert.messageText = "DirtyShot   \(version)"
        let command = areaShortcut.active?.label ?? "Capture Area in the menu"
        alert.informativeText = "Native Mac capture by Ring Labs.\n\nUse \(command) to select an area. Drag from a preview to share, or double-click to edit. Recent images stay in memory until cleared or you quit.\n\nFor scrolling shots, exclude fixed toolbars and scroll down slowly. Press ⌥⌘6 again to finish."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "GitHub")
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(URL(string: "https://github.com/ringgroup/dirtyshot")!)
        }
    }
    @objc private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let path = panel.url else { return }
        guard let src = CGImageSourceCreateWithURL(path as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            report(ShotError.fail("That file could not be opened as an image.")); return
        }
        show(image)
    }
    @objc private func again() {
        guard !busy, let previous else { return }
        busy = true
        dismiss()
        run(previous, mode: .area)
    }
    // Ask macOS on demand. This checks visible displays without saving any pixels.
    @objc private func checkScreenRecording() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await CaptureAccess.checkDisplays()
                let prompt = NSAlert()
                prompt.messageText = "Screen recording access is on"
                prompt.informativeText = "macOS can share your display with this copy of DirtyShot. Choose Capture Area from the menu to try it."
                NSApp.activate(ignoringOtherApps: true)
                prompt.runModal()
            } catch { report(error) }
        }
    }
    private func showCapturePermissionHelp() {
        let prompt = NSAlert()
        prompt.messageText = "Allow screen capture for DirtyShot"
        prompt.informativeText = """
        In System Settings → Privacy & Security → Screen & System Audio Recording, turn on DirtyShot. Quit DirtyShot and reopen it from Applications.

        Already on? If reopening didn't help, quit DirtyShot, remove only DirtyShot from that list, then add it again from Applications and turn it on. Reopen DirtyShot and try again.
        """
        prompt.addButton(withTitle: "Open Settings")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if prompt.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }
    private func begin(_ mode: Mode) {
        if (mode == .movie && movie != nil) || (mode == .scroll && scroll != nil) { stop(); return }
        // Region.source asks ScreenCaptureKit directly. A separate Core Graphics
        // preflight can be stale and must not stop an actual capture request.
        guard !busy else { return }
        busy = true
        dismiss()
        lastScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        DispatchQueue.main.asyncAfter(deadline: .now()+0.14) { [self] in
            switch mode {
            case .display:
                guard let screen = lastScreen, let region = Region(screen: screen) else { busy = false; return }
                run(region, mode: mode)
            case .window:
                // The system window picker does not go through Region.source.
                // Check access here so user cancellation can stay silent.
                Task {
                    do {
                        try await CaptureAccess.checkDisplays()
                        windowShot()
                    } catch {
                        defer { busy = false }
                        report(error)
                    }
                }
            default:
                let message = mode == .scroll ? "Select scrolling content without fixed headers" : mode.title
                picker.select(message) { [weak self] region in
                    guard let region else { self?.busy = false; return }
                    self?.run(region, mode: mode)
                }
            }
        }
    }
    private func run(_ region: Region, mode: Mode) {
        if mode == .area { previous = region }
        if mode == .movie { record(region); return }
        if mode == .scroll { stitch(region); return }
        Task {
            defer { busy = false }
            do {
                let image = try await region.screenshot()
                if mode == .text { extract(image) } else { show(image) }
            } catch { report(error) }
        }
    }

    // Use the system window picker, preserving macOS window shadows and transparency.
    private func windowShot() {
        let process = Process()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = folder.appendingPathComponent("window.png")
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-w", "-x", "-t", "png", url.path]
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                defer { try? FileManager.default.removeItem(at: folder); self?.busy = false }
                guard let data = try? Data(contentsOf: url), let src = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
                self?.show(image)
            }
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            try process.run()
        } catch { try? FileManager.default.removeItem(at: folder); busy = false; report(error) }
    }

    private func stitch(_ region: Region) {
        let grab = Scroller()
        scroll = grab
        controls("Preparing scrolling capture…")
        Task {
            do {
                let image = try await grab.run(region) { [weak self] progress in
                    Task { @MainActor in self?.label?.stringValue = progress }
                }
                finish()
                if let image { show(image) }
            } catch { finish(); report(error) }
        }
    }
    private func record(_ region: Region) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = filename("mp4")
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.title = "Record Selected Area"
        panel.prompt = "Record"
        let info = NSTextField(labelWithString: systemAudio ? "System audio on. Microphone off." : "Video only. System audio and microphone off.")
        panel.accessoryView = info
        guard panel.runModal() == .OK, let url = panel.url else { busy = false; return }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".DirtyShot-\(UUID().uuidString).mp4")
        let writer = Recorder()
        movie = writer
        controls(systemAudio ? "Recording with system audio" : "Recording video only")
        Task {
            await writer.start(region, at: temp, audio: systemAudio) { [weak self] result in
                guard let self else { return }
                self.finish()
                do {
                    let recorded = try result.get()
                    if FileManager.default.fileExists(atPath: url.path) {
                        _ = try FileManager.default.replaceItemAt(url, withItemAt: recorded)
                    } else { try FileManager.default.moveItem(at: recorded, to: url) }
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } catch {
                    self.report(error)
                    if FileManager.default.fileExists(atPath: temp.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([temp])
                    }
                }
                if self.shouldQuit { NSApp.reply(toApplicationShouldTerminate: true) }
            }
        }
    }
    private var label: NSTextField?
    private func controls(_ title: String) {
        let panel = blackPanel(CGSize(width: 318, height: 48), radius: 14)
        let field = NSTextField(labelWithString: title)
        field.font = .systemFont(ofSize: 13, weight: .medium)
        field.frame = CGRect(x: 17, y: 15, width: 240, height: 18)
        label = field
        panel.contentView?.addSubview(field)
        let button = IconButton("stop.circle.fill", "Finish", x: 272, y: 8) { [weak self] in self?.stop() }
        button.contentTintColor = .ember
        panel.contentView?.addSubview(button)
        hud = panel
        status.button?.title = " Stop"
        place(panel, on: lastScreen, centered: true)
    }
    @objc private func stop() {
        label?.stringValue = "Finishing…"
        movie?.stop()
        if let scroll { Task { await scroll.stop() } }
    }
    private func finish() {
        status.button?.title = ""
        hud?.close(); hud = nil; label = nil
        movie = nil; scroll = nil; busy = false
    }

    private func dismiss() { preview?.close(); preview = nil }
    private func show(_ image: CGImage, remember: Bool = true) {
        dismiss()
        if remember { recent.push(image) }
        preview = Preview(image) { [weak self] action in
            guard let self else { return }
            self.dismiss()
            switch action {
            case .copy:
                do {
                    let data = try image.png()
                    let board = NSPasteboard.general
                    board.clearContents()
                    if board.setData(data, forType: .png) { self.notice("Copied") }
                } catch { self.report(error) }
            case .save: self.save(image)
            case .ocr: self.extract(image)
            case .edit: self.edit(image)
            case .pin:
                let panel = pinnedPanel(image)
                panel.delegate = self
                self.pins.append(panel)
            case .forget: self.recent.forget(image)
            case .dismiss: break
            }
        }
    }
    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSPanel { pins.removeAll { $0 === window } }
    }
    private func edit(_ image: CGImage) {
        let id = UUID()
        let editor = Editor(image: image, complete: { [weak self] result in
            self?.recent.forget(image)
            self?.show(result)
        }, finished: { [weak self] in self?.editors[id] = nil })
        editors[id] = editor
        NSApp.activate(ignoringOtherApps: true)
        editor.showWindow(nil)
    }
    private func filename(_ ext: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "DirtyShot \(formatter.string(from: Date())).\(ext)"
    }
    private func save(_ image: CGImage) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = filename("png")
        panel.allowedContentTypes = [.png]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try image.png().write(to: url, options: .atomic); notice("Saved") }
        catch { report(error) }
    }
    private func extract(_ image: CGImage) {
        notice("Reading…")
        Task {
            do {
                let text = try await Task.detached(priority: .userInitiated) { try image.text() }.value
                let board = NSPasteboard.general
                board.clearContents()
                board.setString(text, forType: .string)
                notice("Text copied")
            } catch { report(error) }
        }
    }
    private func notice(_ title: String) {
        let id = UUID()
        alertID = id
        if hud == nil { status.button?.title = " " + title }
        DispatchQueue.main.asyncAfter(deadline: .now()+1.6) { [weak self] in
            if self?.alertID == id && self?.hud == nil { self?.status.button?.title = "" }
        }
    }
    private func report(_ error: Error) {
        if CaptureAccess.wasDenied(error) { showCapturePermissionHelp(); return }
        let alert = NSAlert()
        alert.messageText = "DirtyShot"
        alert.informativeText = error.localizedDescription
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if movie != nil { shouldQuit = true; stop(); return .terminateLater }
        return .terminateNow
    }
}
