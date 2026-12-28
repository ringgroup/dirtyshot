import AppKit

@MainActor
final class ShortcutSetup: NSWindowController, NSWindowDelegate {
    private let shortcut: AreaShortcut
    private let toggle = NSSwitch()
    private let headline = NSTextField(labelWithString: "")
    private let summary = NSTextField(wrappingLabelWithString: "")
    private let instructions = NSTextField(wrappingLabelWithString: "")
    private let settings = NSButton(title: "Open Keyboard Shortcuts…", target: nil, action: nil)
    private let retry = NSButton(title: "Check Again", target: nil, action: nil)
    private var timer: Timer?
    private var settingsFailed = false

    init(shortcut: AreaShortcut) {
        self.shortcut = shortcut
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 290),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: panel)
        panel.title = "Area Shortcut"
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.center()
        guard let root = panel.contentView else { return }

        let title = NSTextField(labelWithString: "Use ⇧⌘4 for area capture")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        toggle.target = self
        toggle.action = #selector(changed)
        toggle.setAccessibilityLabel("Use Shift Command 4 for area capture")
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        let header = NSStackView(views: [title, space, toggle])
        header.alignment = .centerY
        headline.font = .systemFont(ofSize: 13, weight: .semibold)
        summary.font = .systemFont(ofSize: 13)
        instructions.font = .systemFont(ofSize: 12)
        instructions.textColor = .secondaryLabelColor

        settings.target = self
        settings.action = #selector(openKeyboard)
        retry.target = self
        retry.action = #selector(recheck)
        let done = NSButton(title: "Done", target: self, action: #selector(finish))
        done.keyEquivalent = "\r"
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [settings, retry, gap, done])
        let divider = NSBox()
        divider.boxType = .separator
        let column = NSStackView(views: [header, divider, headline, summary, instructions])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 10
        for view in [column, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22).isActive = true
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22).isActive = true
        }
        for view in [header, divider, summary, instructions] as [NSView] {
            view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        column.topAnchor.constraint(equalTo: root.topAnchor, constant: 20).isActive = true
        buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18).isActive = true
        render()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        recheck()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        // Keep setup live while the user has System Settings in front.
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.window?.isVisible == true, self.shortcut.wantsShift else { return }
                self.recheck()
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
    }

    @objc private func finish() { close() }
    @objc private func changed() {
        shortcut.setWantsShift(toggle.state == .on)
        settingsFailed = false
        render()
    }
    @objc private func recheck() {
        shortcut.refresh()
        render()
    }
    @objc private func openKeyboard() {
        let pane = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
        settingsFailed = ![pane + "?Shortcuts", pane].contains { address in
            guard let url = URL(string: address) else { return false }
            return NSWorkspace.shared.open(url)
        }
        render()
    }

    private func render() {
        toggle.state = shortcut.wantsShift ? .on : .off
        let active = shortcut.active
        let route = "System Settings → Keyboard → Keyboard Shortcuts → Screenshots"
        let restore = "To restore the Mac shortcut, turn this switch off and re-enable the shortcut you changed in Screenshots."
        headline.stringValue = active.map { "Active shortcut    " + $0.label } ?? "Use Capture Area from the DirtyShot menu"
        headline.textColor = .labelColor
        retry.isHidden = shortcut.issue == nil
        switch shortcut.issue {
        case .system:
            summary.stringValue = "macOS is using ⇧⌘4. In Screenshots, uncheck or reassign only the row marked ⇧⌘4, usually “Save picture of selected area as a file.”"
            instructions.stringValue = route + "\n\nClick Done in System Settings. DirtyShot will check again automatically."
        case .unknown:
            summary.stringValue = "DirtyShot couldn’t check macOS shortcuts. Confirm ⇧⌘4 is free, then click Check Again."
            instructions.stringValue = route
        case .occupied:
            let key = shortcut.wantsShift ? "⇧⌘4" : "⌥⌘4"
            summary.stringValue = "DirtyShot couldn’t register " + key + ". Check other screenshot apps and macOS shortcuts, then click Check Again."
            instructions.stringValue = route
        case .releaseFailed:
            headline.stringValue = "Restart DirtyShot to finish switching"
            summary.stringValue = "macOS couldn’t release the old shortcut. Use the Capture Area menu until you reopen DirtyShot."
            instructions.stringValue = restore
        case nil:
            if shortcut.wantsShift {
                summary.stringValue = "Press ⇧⌘4 to select an area while DirtyShot is running. DirtyShot remembers your choice when you reopen it."
                instructions.stringValue = restore
            } else {
                summary.stringValue = "With this switch off, DirtyShot uses ⌥⌘4. Turn it on to use ⇧⌘4 instead. DirtyShot will check for conflicts first."
                instructions.stringValue = "If you previously disabled the Mac shortcut, you can re-enable it in " + route + "."
            }
        }
        if settingsFailed { instructions.stringValue = "Open this pane manually.\n" + route }
    }
}
