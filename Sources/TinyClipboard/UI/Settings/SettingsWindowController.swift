import AppKit
import SwiftUI
import TinyClipboardCore

@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var viewModel: SettingsViewModel?

    public func updateTitle(for language: ResolvedLanguage) {
        window?.title = L10n.string("settings.window_title", language: language)
    }

    public func show(
        store: ClipboardStore,
        settings: AppSettings,
        lanSyncServer: LanSyncServer,
        onHotkeyChanged: @escaping (HotkeyConfig) -> Bool,
        onHotkeyRecordingChanged: @escaping (Bool) -> Void,
        onScreenshotHotkeyChanged: @escaping (HotkeyConfig) -> Bool,
        onScrollScreenshotHotkeyChanged: @escaping (HotkeyConfig) -> Bool,
        onRecordHotkeyChanged: ((HotkeyConfig) -> Bool)? = nil,
        onLaunchAtLoginChanged: @escaping (Bool) -> Void,
        onUniformAllFloats: @escaping () -> Void,
        onArrangeAllFloats: @escaping () -> Void
    ) {
        if let window {
            window.title = L10n.string("settings.window_title", language: settings.resolvedLanguage)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let vm = SettingsViewModel()
        self.viewModel = vm

        let rootView = SettingsView(
            store: store,
            settings: settings,
            lanSyncServer: lanSyncServer,
            viewModel: vm,
            onHotkeyChanged: onHotkeyChanged,
            onHotkeyRecordingChanged: onHotkeyRecordingChanged,
            onScreenshotHotkeyChanged: onScreenshotHotkeyChanged,
            onScrollScreenshotHotkeyChanged: onScrollScreenshotHotkeyChanged,
            onRecordHotkeyChanged: onRecordHotkeyChanged,
            onLaunchAtLoginChanged: onLaunchAtLoginChanged,
            onUniformAllFloats: onUniformAllFloats,
            onArrangeAllFloats: onArrangeAllFloats
        )
        let hostingController = NSHostingController(rootView: rootView)

        let screenVF = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let winW = min(740, max(700, screenVF.width - 80))
        let winH = min(680, max(600, screenVF.height - 90))
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: winW, height: winH),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.minSize = NSSize(width: 700, height: 600)
        win.title = L10n.string("settings.window_title", language: settings.resolvedLanguage)
        win.contentViewController = hostingController
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        self.window = win
    }

    public func windowDidResignKey(_ notification: Notification) {
        // Cancel hotkey recording immediately if user clicks away so global hotkey is never left unregistered.
        viewModel?.stopRecording()
    }

    public func windowWillClose(_ notification: Notification) {
        viewModel?.stopRecording()
        viewModel = nil
        window = nil
    }
}
