# DirtyShot

A native, open-source screenshot and recording utility for macOS. Grab a region, mark it up, and drop the result into another app. DirtyShot keeps your captures on your Mac. Click its framing mark in the menu bar or right-click the Dock icon to see the capture commands.

[Try the interactive crop demo](https://dirtyshot.vercel.app) · [Build on a Mac](#build-on-a-mac) · [Report a bug](https://github.com/ringgroup/dirtyshot/issues)

## Install

On an Apple silicon Mac running macOS 15 or later, open [Releases](https://github.com/ringgroup/dirtyshot/releases). Open the DMG and drag DirtyShot to Applications, or unzip the app and move it there. Open the app from Applications. These previews are ad hoc signed and have no Apple notarization. If macOS blocks the download, [build from source](#build-on-a-mac).

## First capture

Press **Option + Command + 4** and drag across one display. The first capture may ask for Screen & System Audio Recording access. After changing that setting, quit and reopen DirtyShot from Applications. In 0.1.2 and later, **Check Screen Recording…** checks whether macOS shares your display with this copy without taking a screenshot. To try editing without screen access, select **Open Image** in the menu bar.

The thumbnail stays visible for nine seconds. Hover to keep it around. Drag the picture into another app that accepts image data. Double-click to edit. Use the controls to copy, save, read text, pin, or discard it.

| Action | Shortcut |
| --- | --- |
| Select an area | ⌥⌘4 by default, optionally ⇧⌘4 |
| Select a window | ⌥⌘5 |
| Capture the display under the pointer | ⌥⌘3 |
| Copy text and QR or barcode contents | ⌥⌘2 |
| Start or finish a scrolling shot | ⌥⌘6 |
| Start or finish an MP4 recording | ⌥⌘7 |

If another utility owns a shortcut, use the corresponding menu item. **Esc** cancels region selection. **Capture Last Area** repeats the last ordinary area shot.

### If screen recording is already on

Quit DirtyShot, saving any recent shots you need first. In **System Settings → Privacy & Security → Screen & System Audio Recording**, select only DirtyShot and click **−**. Use **+** to choose **DirtyShot** from **Applications**, allow access, then reopen that copy. Preview builds are ad hoc signed, so an update may need a fresh grant.

## Use Shift + Command + 4

1. In DirtyShot, choose **Area Shortcut…** and turn on **Use ⇧⌘4 for area capture**. Check the active shortcut shown in the window.
2. If macOS is using it, click **Open Keyboard Shortcuts…**. In **System Settings → Keyboard → Keyboard Shortcuts → Screenshots**, uncheck or reassign only the entry marked ⇧⌘4, usually **Save picture of selected area as a file**. Keep the separate Control shortcut for the clipboard.
3. Click **Done** in System Settings. DirtyShot checks again while the setup window is open. You can also click **Check Again** to retry after freeing the shortcut in another app.

DirtyShot remembers your choice. It keeps ⌥⌘4 available when possible until it can register ⇧⌘4. You can always choose **Capture Area** from its menu. To switch back, turn off the setting in DirtyShot, then re-enable any system shortcut you changed. Quitting DirtyShot releases the shortcut. DirtyShot never writes to your macOS shortcut preferences.

## Markup

Choose an arrow, outline, freehand line, highlight, step number, text, opaque redaction, or crop. Undo with ⌘Z and redo with ⇧⌘Z. **Done** replaces the original entry in Recent Shots with a flattened result. Redactions overwrite pixels in the exported PNG. Copies saved, pinned, dragged, or placed on the clipboard before editing remain unchanged.

## Scrolling and recording

Select only the moving content. Leave fixed toolbars and headers outside the rectangle, scroll down in small increments, then press ⌥⌘6 again. The app compares overlapping frames and skips uncertain matches. If a seam is missed, scroll back slowly. This early implementation handles vertical scrolling in one direction, up to two minutes, 32,000 pixels in height or 48 megapixels. Review the result before relying on it.

For video, select the area, choose the destination, then press Record. Finish with the floating stop control or ⌥⌘7. System audio is off by default. Turn it on in the menu before starting a recording. The microphone and camera are never requested. The MP4 uses H.264 and targets 30 fps.

## Build on a Mac

Use macOS 15 or later, Xcode 16 or newer or the corresponding Command Line Tools, and a recent stable Rust compiler targeting the same architecture as your Mac. No third-party Swift packages or Rust crates are required.

```sh
git clone https://github.com/ringgroup/dirtyshot.git
cd dirtyshot
make test
make run
```

`make zip` packages the native architecture in `.build/`. Run `make dmg` for a drag-to-Applications disk image. The default build is locally ad-hoc signed. It has no Apple Developer ID signature or notarization. macOS may block a downloaded build. Building from source is the recommended installation path.

## Privacy and storage

DirtyShot uses ScreenCaptureKit, the macOS window picker, and Vision. No cloud service, telemetry SDK, or account is involved. Recent Shots holds up to eight images in memory, subject to a memory budget. Clearing the list or quitting discards history. Closing a preview simply dismisses it. The native window picker briefly writes a PNG to a private temporary directory. Video recordings use a temporary MP4 in the destination folder until finalization.

## Code map

| Component | Responsibility |
| --- | --- |
| Core/lib.rs and Core/Bridge.h | Frame alignment, opaque covers, C interface and Rust unit tests |
| Sources/AreaShortcut.swift and Sources/ShortcutSetup.swift | Shortcut selection, conflict detection and setup window |
| Sources/Brand.swift | Shared Dock and menu-bar artwork |
| Sources/Capture.swift | Display selection, screen capture, scrolling loop and MP4 recorder |
| Sources/RecordingPhase.swift | Handles early and repeated stop requests during recording |
| Sources/Pixels.swift | RGBA buffers, frame assembly, OCR, barcodes and recent images |
| Sources/Markup.swift | Native drawing, undo, crop and export |
| Sources/Overlay.swift | Hover, drag, floating previews and pins |
| Sources/App.swift | Menu, permissions, routing, shortcuts and save panels |
| Tests/Tests.swift | Recording transitions, synthetic frames, redaction, crop, PNG, drawing and history checks |

## Preview builds

The Mac workflow tests changes and packages the app. Maintainers can publish a GitHub prerelease by changing the `PREVIEW` file on main to a new tag in the form `v0.1.0-alpha.1`. The preview workflow runs the tests and a menu startup check, verifies the extracted bundle, and attaches an Apple silicon DMG, ZIP and checksum file. Regular code pushes do not publish releases.

## Status

Early preview. Live multi-monitor selection, permissions, scrolling behavior, and movie finalization still need testing on different Macs. There is no cloud sharing, video timeline or automatic horizontal stitching.

DirtyShot is an independent implementation by Ring Labs. The [MIT license](LICENSE) covers the code in this repository.
