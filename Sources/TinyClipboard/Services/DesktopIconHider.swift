import AppKit
import CoreGraphics
import Foundation

/// Visually hides desktop icons instantaneously without restarting Finder or interrupting Finder tasks.
/// Places a click-through wallpaper-backed overlay window strictly above the `.desktopIconWindow` layer
/// on every connected display for instant, zero-flicker visual hiding.
@MainActor
public final class DesktopIconHider {
    public static let shared = DesktopIconHider()

    private var overlayWindows: [NSWindow] = []
    private var screenObserver: NSObjectProtocol?
    private var workspaceObserver: NSObjectProtocol?
    public private(set) var isHidden: Bool = false

    private init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isHidden else { return }
                self.rebuildOverlays()
            }
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isHidden else { return }
                self.rebuildOverlays()
            }
        }
    }

    public func toggle() -> Bool {
        if isHidden {
            showIcons()
        } else {
            hideIcons()
        }
        return isHidden
    }

    public func hideIcons() {
        isHidden = true
        rebuildOverlays()
    }

    public func showIcons() {
        isHidden = false
        teardownOverlays()
    }

    private func teardownOverlays() {
        for win in overlayWindows {
            win.orderOut(nil)
            win.close()
        }
        overlayWindows.removeAll()
    }

    private func rebuildOverlays() {
        teardownOverlays()
        let iconLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

        for screen in NSScreen.screens {
            let win = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            win.setFrame(screen.frame, display: false)
            win.level = iconLevel
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            win.ignoresMouseEvents = true
            win.isOpaque = true
            win.hasShadow = false
            win.isReleasedWhenClosed = false
            win.backgroundColor = NSColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 1.0)

            let view = WallpaperCoverView(frame: CGRect(origin: .zero, size: screen.frame.size))
            if let url = NSWorkspace.shared.desktopImageURL(for: screen),
               let img = NSImage(contentsOf: url) {
                view.wallpaperImage = img
            }
            win.contentView = view
            win.orderFrontRegardless()
            overlayWindows.append(win)
        }
    }
}

private final class WallpaperCoverView: NSView {
    var wallpaperImage: NSImage?

    override func draw(_ dirtyRect: NSRect) {
        guard let img = wallpaperImage else {
            NSColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 1.0).setFill()
            dirtyRect.fill()
            return
        }
        let imgSize = img.size
        guard imgSize.width > 0, imgSize.height > 0 else { return }
        let scale = max(bounds.width / imgSize.width, bounds.height / imgSize.height)
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        let drawRect = CGRect(
            x: (bounds.width - drawW) * 0.5,
            y: (bounds.height - drawH) * 0.5,
            width: drawW,
            height: drawH
        )
        img.draw(in: drawRect, from: .zero, operation: .copy, fraction: 1.0)
    }
}
