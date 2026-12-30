import AppKit
import CoreGraphics
import Foundation
import ImageIO
import TinyClipboardCore
import UniformTypeIdentifiers

/// Central coordinator orchestrating area screenshots, clean independent window screenshots,
/// vertical/horizontal scrolling screenshots, standalone annotation editing, Quick Access overlay,
/// filename templates, clipboard persistence, pinning, and saving.
@MainActor
public final class ScreenshotCoordinator {
    private let settings: AppSettings
    private let database: DatabaseManager
    private let imageStore: ImageStore
    private let store: ClipboardStore
    private let monitor: ClipboardMonitor
    private let floatingCardManager: FloatingCardManager

    private let overlayController: ScreenshotOverlayController
    private let scrollingController: ScrollingCaptureController
    private let editorController: AnnotationEditorWindowController
    public let quickAccessController: QuickAccessOverlayController
    private let delayController = ScreenshotDelayController()
    public let annotationHistoryStore: AnnotationHistoryStore?
    public var onStartRecording: ((CGRect, RecordingOutputFormat) -> Void)?

    private var lastCapturedAppName: String?
    private var lastCapturedWindowTitle: String?
    private var saveSequence: Int = 0

    public var onHideMainPanel: (() -> Void)?

    public init(
        settings: AppSettings,
        database: DatabaseManager,
        imageStore: ImageStore,
        store: ClipboardStore,
        monitor: ClipboardMonitor,
        floatingCardManager: FloatingCardManager,
        annotationHistoryStore: AnnotationHistoryStore? = nil
    ) {
        self.settings = settings
        self.database = database
        self.imageStore = imageStore
        self.store = store
        self.monitor = monitor
        self.floatingCardManager = floatingCardManager
        self.annotationHistoryStore = annotationHistoryStore

        self.overlayController = ScreenshotOverlayController(settings: settings)
        self.scrollingController = ScrollingCaptureController(settings: settings)
        self.editorController = AnnotationEditorWindowController(settings: settings)
        self.quickAccessController = QuickAccessOverlayController(settings: settings)

        wireCallbacks()
    }

    private func wireCallbacks() {
        overlayController.onFinishCopy = { [weak self] img in
            self?.saveAndCopy(image: img, copyToPasteboard: true, allowAutoSave: true, showQuickAccess: true)
        }
        overlayController.onFinishPin = { [weak self] img in
            self?.saveAndPin(image: img)
        }
        overlayController.onFinishSave = { [weak self] img in
            self?.saveWithPanel(image: img)
        }
        overlayController.onOCRImage = { [weak self] img in
            self?.runOCR(on: img)
        }
        overlayController.onQRImage = { [weak self] img in
            self?.runQR(on: img)
        }
        overlayController.onSaveAnnotationProject = { [weak self] id, title, base, anns in
            self?.persistAnnotationProject(id: id, title: title, baseImage: base, annotations: anns)
        }
        overlayController.onStartScrollCapture = { [weak self] appKitRect in
            self?.scrollingController.start(appKitRect: appKitRect, direction: .vertical)
        }
        overlayController.onStartRecording = { [weak self] appKitRect, format in
            self?.onStartRecording?(appKitRect, format)
        }
        overlayController.onCopyColorHex = { [weak self] hex in
            self?.copyColorHex(hex)
        }
        overlayController.onCaptureCleanWindow = { [weak self] windowID in
            self?.captureCleanWindow(windowID: windowID)
        }
        overlayController.onCaptureMetaUpdated = { [weak self] owner, title in
            self?.lastCapturedAppName = owner
            self?.lastCapturedWindowTitle = title
        }

        scrollingController.onFinishEdit = { [weak self] img in
            guard let self else { return }
            self.editorController.open(
                image: img,
                title: L10n.string("shot.editor.scroll_title", language: self.settings.resolvedLanguage)
            )
        }
        scrollingController.onFinishCopy = { [weak self] img in
            self?.saveAndCopy(image: img, copyToPasteboard: true, allowAutoSave: true, showQuickAccess: true)
        }
        scrollingController.onFinishSave = { [weak self] img in
            self?.saveWithPanel(image: img)
        }

        editorController.onCopyImage = { [weak self] img in
            self?.saveAndCopy(image: img, copyToPasteboard: true, allowAutoSave: true, showQuickAccess: true)
        }
        editorController.onPinImage = { [weak self] img in
            self?.saveAndPin(image: img)
        }
        editorController.onSaveImage = { [weak self] img in
            self?.saveWithPanel(image: img)
        }
        editorController.onOCRImage = { [weak self] img in
            self?.runOCR(on: img)
        }
        editorController.onQRImage = { [weak self] img in
            self?.runQR(on: img)
        }
        editorController.onSaveAnnotationProject = { [weak self] id, title, base, anns in
            self?.persistAnnotationProject(id: id, title: title, baseImage: base, annotations: anns)
        }

        quickAccessController.onCopy = { [weak self] _, img in
            self?.copyImageToPasteboard(img)
        }
        quickAccessController.onEdit = { [weak self] _, img in
            guard let self else { return }
            self.editorController.open(image: img, title: L10n.string("shot.editor.title", language: self.settings.resolvedLanguage))
        }
        quickAccessController.onPin = { [weak self] item in
            self?.floatingCardManager.float(item: item)
        }
        quickAccessController.onOCR = { [weak self] img in
            self?.runOCR(on: img)
        }
        quickAccessController.onSave = { [weak self] img in
            self?.saveWithPanel(image: img)
        }
    }

    // MARK: - Public Entry Points

    public func startAreaScreenshot(delaySeconds: Int? = nil) {
        if delayController.isRunning {
            delayController.cancel()
            return
        }
        if scrollingController.isActive {
            scrollingController.cancel()
        }
        if overlayController.isActive {
            overlayController.cancel()
            return
        }
        onHideMainPanel?()

        let delay = delaySeconds ?? settings.screenshotDelaySeconds
        if delay > 0 {
            delayController.start(seconds: delay, language: settings.resolvedLanguage) { [weak self] in
                self?.overlayController.start(mode: .area)
            }
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.overlayController.start(mode: .area)
        }
    }

    /// Launches the overlay in instant clean independent-window capture mode (transparent alpha + optional shadow).
    public func startCleanWindowScreenshot() {
        cancelActiveCaptures()
        onHideMainPanel?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.overlayController.start(mode: .area, cleanWindowOnly: true)
        }
    }

    /// Captures the full primary screen and immediately runs offline Vision OCR on it.
    public func startInstantScreenOCR() {
        cancelActiveCaptures()
        onHideMainPanel?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            guard let self else { return }
            self.overlayController.start(mode: .area)
        }
    }

    private func captureCleanWindow(windowID: CGWindowID) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let includeShadow = self.settings.screenshotCleanWindowIncludeShadow
            guard let img = await ScreenCaptureService.shared.captureWindowClean(
                windowID: windowID,
                includeShadow: includeShadow
            ) else {
                return
            }
            self.saveAndCopy(image: img, copyToPasteboard: true, allowAutoSave: true, showQuickAccess: true)
        }
    }

    public func openAnnotationHistoryEntry(_ entry: AnnotationHistoryEntry) {
        guard let historyStore = annotationHistoryStore else { return }
        let url = historyStore.baseImageURL(for: entry)
        guard let cgImage = VisionOCRService.loadCGImage(from: url) else { return }
        onHideMainPanel?()
        editorController.open(
            image: cgImage,
            title: entry.title,
            projectID: entry.id,
            initialAnnotations: entry.annotations
        )
    }

    private func persistAnnotationProject(id: UUID, title: String, baseImage: CGImage, annotations: [AnnotationItem]) {
        guard let historyStore = annotationHistoryStore,
              !annotations.isEmpty,
              let pngData = ScreenCaptureService.pngData(from: baseImage) else { return }
        let w = baseImage.width
        let h = baseImage.height
        DispatchQueue.global(qos: .utility).async {
            _ = try? historyStore.saveProject(
                id: id,
                title: title,
                basePNGData: pngData,
                annotations: annotations,
                imageWidth: w,
                imageHeight: h
            )
        }
    }

    private func runOCR(on image: CGImage) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let text = await VisionOCRService.recognizeText(in: image)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self.store.showToast(L10n.string("action.ocr_empty", language: self.settings.resolvedLanguage))
                return
            }
            OCRResultWindowController.shared.present(
                text: text,
                language: self.settings.resolvedLanguage,
                onCopy: { [weak self] copied in
                    self?.store.copyAuxiliaryText(copied)
                },
                onSaveToHistory: { [weak self] savedText in
                    self?.store.saveSyntheticTextToHistory(savedText, sourceApp: "Clipo OCR")
                }
            )
        }
    }

    private func runQR(on image: CGImage) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let codes = await VisionOCRService.detectQRCodes(in: image)
            guard !codes.isEmpty else {
                self.store.showToast(L10n.string("action.qr_empty", language: self.settings.resolvedLanguage))
                return
            }
            OCRResultWindowController.shared.present(
                text: codes.joined(separator: "\n"),
                language: self.settings.resolvedLanguage,
                onCopy: { [weak self] copied in
                    self?.store.copyAuxiliaryText(copied)
                },
                onSaveToHistory: { [weak self] savedText in
                    self?.store.saveSyntheticTextToHistory(savedText, sourceApp: "Clipo QR")
                }
            )
        }
    }

    public func startScrollScreenshot(direction: ScrollDirection = .vertical) {
        if scrollingController.isActive {
            scrollingController.cancel()
            return
        }
        if overlayController.isActive {
            overlayController.cancel()
        }
        onHideMainPanel?()
        overlayController.onStartScrollCapture = { [weak self] appKitRect in
            self?.scrollingController.start(appKitRect: appKitRect, direction: direction)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.overlayController.start(mode: .scroll)
        }
    }

    /// Launches the overlay in dedicated Area Recording mode so user selects a region/window to record.
    public func startAreaRecording() {
        cancelActiveCaptures()
        onHideMainPanel?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.overlayController.start(mode: .record)
        }
    }

    /// Opens an existing clipboard image item in the full annotation editor.
    public func editClipboardImage(_ item: ClipboardItem) {
        guard item.type == .image,
              let url = imageStore.url(forRelativePath: item.imagePath),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return
        }
        onHideMainPanel?()
        editorController.open(
            image: cgImage,
            title: L10n.string("shot.editor.title", language: settings.resolvedLanguage)
        )
    }

    public func cancelActiveCaptures() {
        delayController.cancel()
        overlayController.cancel()
        scrollingController.cancel()
    }

    // MARK: - Persistence, Clipboard, Pinning & File Save

    private func formattedFilename(width: Int, height: Int, ext: String) -> String {
        saveSequence += 1
        return FilenameTemplateEngine.render(
            template: settings.screenshotFilenameTemplate,
            date: Date(),
            appName: lastCapturedAppName,
            windowTitle: lastCapturedWindowTitle,
            width: width,
            height: height,
            sequence: saveSequence,
            fileExtension: ext
        )
    }

    @discardableResult
    private func persistImage(_ image: CGImage) -> (item: ClipboardItem, pngData: Data)? {
        guard let pngData = ScreenCaptureService.pngData(from: image) else { return nil }
        let hash = ContentHasher.sha256(data: pngData, prefix: "img")
        let id = UUID()
        guard let info = try? imageStore.saveImage(pngData: pngData, id: id) else {
            return nil
        }

        let item = ClipboardItem(
            id: id,
            contentHash: hash,
            type: .image,
            imagePath: info.imageRelativePath,
            thumbPath: info.thumbRelativePath,
            sourceApp: "Clipo",
            sourceBundleID: Bundle.main.bundleIdentifier,
            byteSize: info.byteSize,
            imageWidth: info.width,
            imageHeight: info.height
        )

        if let res = try? database.upsert(item) {
            if res.wasDeduplicated {
                imageStore.deleteFiles(relativePaths: [info.imageRelativePath, info.thumbRelativePath].compactMap { $0 })
            }
            store.ingestLiveItem(res.item)
            return (res.item, pngData)
        }

        return (item, pngData)
    }

    private func copyImageToPasteboard(_ image: CGImage) {
        guard let pngData = ScreenCaptureService.pngData(from: image) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        let pbItem = NSPasteboardItem()
        pbItem.setData(pngData, forType: .png)
        if let nsImg = NSImage(data: pngData), let tiff = nsImg.tiffRepresentation {
            pbItem.setData(tiff, forType: .tiff)
        }
        pb.writeObjects([pbItem])
        monitor.markSelfWrite(changeCount: pb.changeCount)
    }

    private func saveAndCopy(image: CGImage, copyToPasteboard: Bool, allowAutoSave: Bool = false, showQuickAccess: Bool = false) {
        guard let persisted = persistImage(image) else { return }
        if copyToPasteboard {
            let pb = NSPasteboard.general
            pb.clearContents()
            let pbItem = NSPasteboardItem()
            pbItem.setData(persisted.pngData, forType: .png)
            if let nsImg = NSImage(data: persisted.pngData), let tiff = nsImg.tiffRepresentation {
                pbItem.setData(tiff, forType: .tiff)
            }
            pb.writeObjects([pbItem])
            monitor.markSelfWrite(changeCount: pb.changeCount)
        }
        if allowAutoSave {
            autoSaveToConfiguredDirectories(pngData: persisted.pngData, width: image.width, height: image.height)
        }
        if showQuickAccess {
            quickAccessController.present(image: image, item: persisted.item, pngData: persisted.pngData)
        }
    }

    private func saveAndPin(image: CGImage) {
        guard let persisted = persistImage(image) else { return }
        if settings.screenshotAutoCopyToClipboard {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(persisted.pngData, forType: .png)
            monitor.markSelfWrite(changeCount: pb.changeCount)
        }
        autoSaveToConfiguredDirectories(pngData: persisted.pngData, width: image.width, height: image.height)
        floatingCardManager.float(item: persisted.item)
    }

    private func autoSaveToConfiguredDirectories(pngData: Data, width: Int, height: Int) {
        guard settings.screenshotAutoSaveEnabled else { return }
        let targets = settings.resolvedScreenshotSaveDirectoryURLs()
        guard !targets.isEmpty else { return }

        let baseFilename = formattedFilename(width: width, height: height, ext: "png")

        let fm = FileManager.default
        for target in targets {
            let needsStop = target.isSecurityScoped ? target.url.startAccessingSecurityScopedResource() : false
            defer {
                if needsStop {
                    target.url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                try fm.createDirectory(at: target.url, withIntermediateDirectories: true)
                let destURL = LanSyncFileSanitizer.uniqueDestinationURL(in: target.url, filename: baseFilename)
                try pngData.write(to: destURL, options: .atomic)
            } catch {
                NSLog("[Clipo] Failed to auto-save screenshot to \(target.url.path): \(error.localizedDescription)")
            }
        }
    }

    private func copyColorHex(_ hex: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(hex, forType: .string)
    }

    private func saveWithPanel(image: CGImage) {
        let lang = settings.resolvedLanguage
        NSApp.activate(ignoringOtherApps: true)

        let defaultFmt = settings.screenshotExportFormat
        let defaultName = formattedFilename(width: image.width, height: image.height, ext: defaultFmt.fileExtension)

        let panel = NSSavePanel()
        panel.title = L10n.string("shot.save.title", language: lang)
        panel.nameFieldStringValue = defaultName
        panel.allowedContentTypes = ImageExportService.allowedUTTypes(defaultFormat: defaultFmt)
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            let ext = url.pathExtension.lowercased()
            let fmt: AppSettings.ScreenshotExportFormat = ext == "heic" ? .heic : ((ext == "jpg" || ext == "jpeg") ? .jpeg : .png)
            if let data = ImageExportService.encode(image: image, format: fmt, quality: settings.screenshotExportQuality) {
                try? data.write(to: url, options: .atomic)
            }
            if settings.screenshotAutoCopyToClipboard {
                saveAndCopy(image: image, copyToPasteboard: true, allowAutoSave: false, showQuickAccess: false)
            } else {
                _ = persistImage(image)
            }
        }
    }
}
