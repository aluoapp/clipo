import AppKit
import Foundation
import SwiftUI
import TinyClipboardCore

@MainActor
final class RecordingHUDViewModel: ObservableObject {
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var isPaused: Bool = false
    @Published var format: RecordingOutputFormat = .mp4
    @Published var language: ResolvedLanguage = .zhHans
    @Published var pulseOn: Bool = true
}

private struct RecordingHUDView: View {
    @ObservedObject var vm: RecordingHUDViewModel
    let onTogglePause: () -> Void
    let onStop: () -> Void
    let onCancel: () -> Void

    private func t(_ key: String) -> String { L10n.string(key, language: vm.language) }

    private var formattedTime: String {
        let total = max(0, Int(vm.elapsedSeconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    var body: some View {
        HStack(spacing: 10) {
            // Drag grip
            WindowDragHeaderView()
                .frame(width: 14, height: 26)
                .overlay(
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary.opacity(0.7))
                        .allowsHitTesting(false)
                )

            // Pulsing recording status dot + timer
            HStack(spacing: 6) {
                Circle()
                    .fill(vm.isPaused ? Color.orange : Color.red)
                    .frame(width: 9, height: 9)
                    .opacity(vm.isPaused ? 0.95 : (vm.pulseOn ? 1.0 : 0.35))

                Text(formattedTime)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.primary)

                Text(vm.format.displayName)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }

            Divider()
                .frame(height: 16)

            // Pause / Resume
            Button(action: onTogglePause) {
                Image(systemName: vm.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.09)))
            }
            .buttonStyle(.plain)
            .help(t(vm.isPaused ? "rec.hud.resume" : "rec.hud.pause"))

            // Stop & open Studio Mode
            Button(action: onStop) {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(Color.white)
                        .frame(width: 9, height: 9)
                    Text(t("rec.hud.stop"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(Color.red.opacity(0.92)))
            }
            .buttonStyle(.plain)
            .help(t("rec.hud.stop"))

            // Cancel & discard
            Button(action: onCancel) {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 26)
            }
            .buttonStyle(.plain)
            .help(t("rec.hud.cancel"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.32), radius: 14, x: 0, y: 6)
    }
}

private final class RecordingHUDPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.setFrame(contentRect, display: false)
        self.level = .statusBar
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isMovableByWindowBackground = false
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class RecordingHUDController {
    private var panel: RecordingHUDPanel?
    private let viewModel = RecordingHUDViewModel()
    private var pulseTimer: Timer?

    public var onTogglePause: (() -> Void)?
    public var onStop: (() -> Void)?
    public var onCancel: (() -> Void)?

    public init() {}

    public func show(format: RecordingOutputFormat, language: ResolvedLanguage) {
        viewModel.elapsedSeconds = 0
        viewModel.isPaused = false
        viewModel.format = format
        viewModel.language = language
        viewModel.pulseOn = true

        if panel == nil {
            let root = RecordingHUDView(
                vm: viewModel,
                onTogglePause: { [weak self] in self?.onTogglePause?() },
                onStop: { [weak self] in self?.onStop?() },
                onCancel: { [weak self] in self?.onCancel?() }
            )
            let host = NSHostingView(rootView: root)
            let size = host.fittingSize
            let p = RecordingHUDPanel(contentRect: NSRect(origin: .zero, size: size))
            p.contentView = host
            self.panel = p
        } else if let host = panel?.contentView {
            let size = host.fittingSize
            panel?.setContentSize(size)
        }

        if let panel {
            let screen = NSScreen.main ?? NSScreen.screens.first
            let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
            let size = panel.frame.size
            let origin = NSPoint(x: vf.midX - size.width * 0.5, y: vf.maxY - size.height - 20)
            panel.setFrameOrigin(origin)
            panel.orderFrontRegardless()
        }

        pulseTimer?.invalidate()
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.viewModel.isPaused else { return }
                self.viewModel.pulseOn.toggle()
            }
        }
    }

    public func update(elapsed: TimeInterval, isPaused: Bool) {
        viewModel.elapsedSeconds = elapsed
        viewModel.isPaused = isPaused
        if isPaused {
            viewModel.pulseOn = true
        }
    }

    public func hide() {
        pulseTimer?.invalidate()
        pulseTimer = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }
}
