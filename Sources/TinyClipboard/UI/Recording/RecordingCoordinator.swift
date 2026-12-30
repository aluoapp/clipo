import AppKit
import Combine
import CoreGraphics
import Foundation
import TinyClipboardCore

@MainActor
public final class RecordingCoordinator {
    private let settings: AppSettings
    private let recorder = ScreenRecordingService()
    private let hudController = RecordingHUDController()
    private let studioEditor = RecordingStudioEditorWindowController()
    private let delayController = ScreenshotDelayController()
    private let quickAccessController: QuickAccessOverlayController
    private let monitor: ClipboardMonitor
    private let store: ClipboardStore
    private let database: DatabaseManager

    private var cancellables: Set<AnyCancellable> = []
    private var saveSequence = 0
    private var didHideIconsForRecording = false
    private var activeProject: RecordingProject?
    private var activeProjectDir: URL?

    public var isRecording: Bool { recorder.isRecording }
    public var onRecordingStateChanged: ((Bool, TimeInterval) -> Void)?

    public init(
        settings: AppSettings,
        database: DatabaseManager,
        store: ClipboardStore,
        monitor: ClipboardMonitor,
        quickAccessController: QuickAccessOverlayController
    ) {
        self.settings = settings
        self.database = database
        self.store = store
        self.monitor = monitor
        self.quickAccessController = quickAccessController
        wireCallbacks()
    }

    private func wireCallbacks() {
        recorder.$elapsedSeconds
            .receive(on: DispatchQueue.main)
            .sink { [weak self] elapsed in
                guard let self, self.recorder.isRecording else { return }
                self.hudController.update(elapsed: elapsed, isPaused: self.recorder.isPaused)
                self.onRecordingStateChanged?(true, elapsed)
            }
            .store(in: &cancellables)

        recorder.$isPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] paused in
                guard let self, self.recorder.isRecording else { return }
                self.hudController.update(elapsed: self.recorder.elapsedSeconds, isPaused: paused)
            }
            .store(in: &cancellables)

        recorder.onUnexpectedError = { [weak self] err in
            self?.handleRecordingError(err)
        }

        hudController.onTogglePause = { [weak self] in
            self?.recorder.togglePause()
        }
        hudController.onStop = { [weak self] in
            self?.stopRecording()
        }
        hudController.onCancel = { [weak self] in
            self?.cancelRecording()
        }

        studioEditor.onExportFinished = { [weak self] url, format, preview in
            self?.handleExportedFile(url: url, format: format, preview: preview)
        }
    }

    // MARK: - Start Entry Points

    public func toggleFullScreenRecording(format: RecordingOutputFormat = .mp4, delaySeconds: Int? = nil) {
        if recorder.isRecording {
            stopRecording()
            return
        }
        if delayController.isRunning {
            delayController.cancel()
            return
        }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let displayID = ScreenCaptureService.displayID(for: screen)
        startRecording(
            target: .display(displayID: displayID, appKitRect: screen.frame),
            format: format,
            delaySeconds: delaySeconds
        )
    }

    public func startRecording(
        target: ScreenRecordingTarget,
        format: RecordingOutputFormat = .mp4,
        delaySeconds: Int? = nil
    ) {
        guard !recorder.isRecording else { return }
        if delayController.isRunning {
            delayController.cancel()
            return
        }

        let delay = delaySeconds ?? settings.recordingCountdownSeconds
        if delay > 0 {
            delayController.start(seconds: delay, language: settings.resolvedLanguage) { [weak self] in
                self?.beginCapture(target: target, format: format)
            }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                self?.beginCapture(target: target, format: format)
            }
        }
    }

    private func beginCapture(target: ScreenRecordingTarget, format: RecordingOutputFormat) {
        if settings.recordingHideDesktopIcons && !DesktopIconHider.shared.isHidden {
            DesktopIconHider.shared.hideIcons()
            didHideIconsForRecording = true
        }

        let studioDefaults = settings.recordingStudioSettings

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.recorder.startRecording(
                    target: target,
                    format: format,
                    fps: self.settings.recordingFPS,
                    captureSystemAudio: self.settings.recordingCaptureSystemAudio,
                    captureMicrophone: self.settings.recordingCaptureMicrophone,
                    studioSettings: studioDefaults
                )
                if self.settings.screenshotPlaySound {
                    NSSound(named: "Tink")?.play()
                }
                self.hudController.show(format: format, language: self.settings.resolvedLanguage)
                self.onRecordingStateChanged?(true, 0)
            } catch {
                self.restoreDesktopIconsIfNeeded()
                self.handleRecordingError(error)
            }
        }
    }

    public func stopRecording() {
        guard recorder.isRecording else { return }
        hudController.hide()
        onRecordingStateChanged?(false, 0)

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.restoreDesktopIconsIfNeeded() }
            do {
                let result = try await self.recorder.stopRecording()
                if self.settings.screenshotPlaySound {
                    NSSound(named: "Glass")?.play()
                }
                self.activeProject = result.project
                self.activeProjectDir = result.projectDirectory

                // Open Studio Mode Editor immediately so user gets instant auto-zoom + smooth cursor + backdrop preview!
                self.openStudioEditor(project: result.project, projectDir: result.projectDirectory)
            } catch {
                self.handleRecordingError(error)
            }
        }
    }

    public func cancelRecording() {
        if delayController.isRunning {
            delayController.cancel()
        }
        guard recorder.isRecording else { return }
        hudController.hide()
        onRecordingStateChanged?(false, 0)

        Task { @MainActor [weak self] in
            await self?.recorder.cancelRecording()
            self?.restoreDesktopIconsIfNeeded()
        }
    }

    public func openStudioEditor(project: RecordingProject, projectDir: URL) {
        studioEditor.open(
            project: project,
            projectDir: projectDir,
            language: settings.resolvedLanguage,
            filenameProvider: { [weak self] _ in
                guard let self else { return "Clipo_Recording" }
                return self.makeFilename(for: project)
            }
        )
    }

    private func makeFilename(for project: RecordingProject) -> String {
        saveSequence += 1
        return FilenameTemplateEngine.render(
            template: settings.screenshotFilenameTemplate,
            appName: project.sourceApp ?? "Clipo",
            windowTitle: project.windowTitle ?? "Recording",
            width: project.videoWidth,
            height: project.videoHeight,
            sequence: saveSequence
        )
    }

    private func handleExportedFile(url: URL, format: RecordingOutputFormat, preview: NSImage?) {
        // Copy file URL to pasteboard for instant paste into Finder / Slack / WeChat / Electron
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        monitor.markSelfWrite(changeCount: pb.changeCount)

        // Add to clipboard history as a .file entry
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int) ?? 0
        let item = ClipboardItem(
            contentHash: ContentHasher.sha256(string: url.path, prefix: "file"),
            type: .file,
            textContent: url.lastPathComponent,
            fileURLs: [url.path],
            sourceApp: "Clipo",
            sourceBundleID: Bundle.main.bundleIdentifier,
            byteSize: size
        )
        if let saved = try? database.upsert(item) {
            store.ingestLiveItem(saved.item)
        }

        // Slide into Quick Access overlay for instant drag-out sharing
        if let preview {
            quickAccessController.presentExportedMedia(
                preview: preview,
                fileURL: url,
                badge: format.displayName,
                onOpenStudio: { [weak self] in
                    guard let self, let proj = self.activeProject, let dir = self.activeProjectDir else { return }
                    self.openStudioEditor(project: proj, projectDir: dir)
                }
            )
        }
    }

    private func restoreDesktopIconsIfNeeded() {
        if didHideIconsForRecording {
            didHideIconsForRecording = false
            DesktopIconHider.shared.showIcons()
        }
    }

    private func handleRecordingError(_ error: Error) {
        hudController.hide()
        onRecordingStateChanged?(false, 0)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.string("rec.error.title", language: settings.resolvedLanguage)
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: L10n.string("action.ok", language: settings.resolvedLanguage))
        if case ScreenRecordingError.permissionDenied = error {
            alert.addButton(withTitle: L10n.string("shot.perm.open_settings", language: settings.resolvedLanguage))
            if alert.runModal() == .alertSecondButtonReturn {
                ScreenCaptureService.shared.openScreenRecordingSettings()
            }
            return
        }
        alert.runModal()
    }
}
