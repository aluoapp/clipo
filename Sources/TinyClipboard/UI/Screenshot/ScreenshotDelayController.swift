import AppKit
import Foundation
import SwiftUI
import TinyClipboardCore

@MainActor
final class ScreenshotDelayViewModel: ObservableObject {
    @Published var remainingSeconds: Int
    @Published var language: ResolvedLanguage

    init(seconds: Int, language: ResolvedLanguage) {
        self.remainingSeconds = seconds
        self.language = language
    }
}

struct ScreenshotDelayHUDView: View {
    @ObservedObject var viewModel: ScreenshotDelayViewModel
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text("\(viewModel.remainingSeconds)")
                .font(.system(size: 46, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
            Text(L10n.format("shot.delay.title", language: viewModel.language, viewModel.remainingSeconds))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
            Text(L10n.string("shot.delay.cancel", language: viewModel.language))
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.68))
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 18)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.76))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
        .onTapGesture {
            onCancel()
        }
    }
}

/// Floating countdown HUD for delayed screenshots (3s / 5s) so users can open menus or tooltips first.
@MainActor
public final class ScreenshotDelayController {
    private var panel: NSPanel?
    private var countdownTask: Task<Void, Never>?
    private var escGlobalMonitor: Any?
    private var escLocalMonitor: Any?

    public var isRunning: Bool { countdownTask != nil }

    public init() {}

    public func start(seconds: Int, language: ResolvedLanguage, onComplete: @escaping () -> Void) {
        cancel()
        let total = max(1, seconds)
        let vm = ScreenshotDelayViewModel(seconds: total, language: language)

        let hudView = ScreenshotDelayHUDView(viewModel: vm) { [weak self] in
            self?.cancel()
        }
        let host = NSHostingView(rootView: hudView)
        let size = host.fittingSize

        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let rect = NSRect(
            x: round(visible.midX - size.width / 2),
            y: round(visible.midY - size.height / 2),
            width: round(size.width),
            height: round(size.height)
        )

        let win = NSPanel(
            contentRect: rect,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        win.level = .screenSaver
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.isMovableByWindowBackground = false
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        win.contentView = host
        win.orderFrontRegardless()
        self.panel = win

        installEscapeMonitors()

        countdownTask = Task { @MainActor [weak self] in
            for remaining in stride(from: total, through: 1, by: -1) {
                if Task.isCancelled { return }
                vm.remainingSeconds = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard let self, !Task.isCancelled else { return }
            self.cancel()
            // Wait 2 VSync frames so WindowServer completely clears the countdown HUD before screenshot
            await DisplayRefreshWaiter.wait(frames: 2, timeoutMs: 100)
            onComplete()
        }
    }

    public func cancel() {
        countdownTask?.cancel()
        countdownTask = nil
        if let m = escGlobalMonitor {
            NSEvent.removeMonitor(m)
            escGlobalMonitor = nil
        }
        if let m = escLocalMonitor {
            NSEvent.removeMonitor(m)
            escLocalMonitor = nil
        }
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    private func installEscapeMonitors() {
        escGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor [weak self] in
                    self?.cancel()
                }
            }
        }
        escLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.cancel()
                return nil
            }
            return event
        }
    }
}
