import AppKit
import Combine
import CoreGraphics
import Foundation
import SwiftUI
import TinyClipboardCore

/// Standalone scrollable annotation editor window with:
/// - Full annotation suite (Spotlight, 4 Mosaic styles, 4 Arrow styles, 6 Text styles, Emoji, Image stickers, Snapping)
/// - Live procedural background beautification (gradients, solid, transparent, padding, radius, shadow, aspect ratio)
/// - Non-destructive Crop, Rotate 90°, Flip H/V, Resize 50%
/// - Annotation style presets persistence
@MainActor
public final class AnnotationEditorWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var canvasView: AnnotationCanvasView?
    private var scrollView: NSScrollView?
    private var wrapperView: FlippedCanvasWrapper?
    private var dimBadge: NSTextField?
    private var currentProjectID: UUID = UUID()
    private var currentTitle: String = ""
    private var currentScale: CGFloat = 2.0
    private var cancellables: Set<AnyCancellable> = []
    private let settings: AppSettings

    public var onCopyImage: ((CGImage) -> Void)?
    public var onPinImage: ((CGImage) -> Void)?
    public var onSaveImage: ((CGImage) -> Void)?
    public var onOCRImage: ((CGImage) -> Void)?
    public var onQRImage: ((CGImage) -> Void)?
    public var onSaveAnnotationProject: ((UUID, String, CGImage, [AnnotationItem]) -> Void)?

    public init(settings: AppSettings) {
        self.settings = settings
        super.init()
    }

    public func open(
        image: CGImage,
        title: String? = nil,
        projectID: UUID = UUID(),
        initialAnnotations: [AnnotationItem] = []
    ) {
        close()
        cancellables.removeAll()
        self.currentProjectID = projectID
        let lang = settings.resolvedLanguage
        self.currentTitle = title ?? L10n.string("shot.editor.title", language: lang)
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let scale = max(1.0, screen?.backingScaleFactor ?? 2.0)
        self.currentScale = scale

        let canvasSize = computeLogicalCanvasSize(for: image, visibleFrame: visibleFrame, scale: scale)

        let toolbarReserveH: CGFloat = 128
        let winW = max(760, min(visibleFrame.width - 60, canvasSize.width + 120))
        let winH = max(420, min(visibleFrame.height - 50, canvasSize.height + toolbarReserveH + 80))

        let state = AnnotationSessionState(initialTool: .arrow)
        state.toolLocked = settings.annotationToolLocked
        state.backgroundSettings = settings.screenshotBackgroundSettings
        state.presets = settings.annotationPresets
        if !initialAnnotations.isEmpty {
            state.loadInitialAnnotations(initialAnnotations)
        }

        let canvas = AnnotationCanvasView(baseImage: image, state: state, logicalSize: canvasSize)
        self.canvasView = canvas

        let container = NSView(frame: CGRect(x: 0, y: 0, width: winW, height: winH))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1.0).cgColor

        let scroll = NSScrollView(frame: CGRect(x: 0, y: toolbarReserveH, width: winW, height: winH - toolbarReserveH))
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1.0)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        self.scrollView = scroll

        let wrapper = FlippedCanvasWrapper(frame: CGRect(x: 0, y: 0, width: winW - 24, height: winH - toolbarReserveH - 20))
        self.wrapperView = wrapper
        wrapper.addSubview(canvas)
        scroll.documentView = wrapper
        container.addSubview(scroll)

        let badge = NSTextField(labelWithString: "\(image.width) × \(image.height) px")
        badge.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        badge.textColor = NSColor.white.withAlphaComponent(0.55)
        badge.frame = CGRect(x: 14, y: 8, width: 190, height: 16)
        badge.autoresizingMask = [.maxXMargin, .maxYMargin]
        container.addSubview(badge)
        self.dimBadge = badge

        // Live WYSIWYG background framing preview
        state.$backgroundSettings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] bg in
                self?.settings.screenshotBackgroundSettings = bg
                self?.relayoutCanvasWithBackground(bg)
            }
            .store(in: &cancellables)

        relayoutCanvasWithBackground(state.backgroundSettings)

        if let docView = scroll.documentView {
            docView.scroll(CGPoint(x: 0, y: 0))
        }

        let toolbar = AnnotationToolbarView(
            state: state,
            language: lang,
            showScrollCaptureButton: false,
            showEditorTransformButtons: true,
            onOCR: { [weak self] in
                guard let self, let final = self.canvasView?.renderFinalImage(includeBackground: false) else { return }
                self.onOCRImage?(final)
            },
            onQR: { [weak self] in
                guard let self, let final = self.canvasView?.renderFinalImage(includeBackground: false) else { return }
                self.onQRImage?(final)
            },
            onRotate: { [weak self] in
                self?.applyImageTransform { AnnotationRenderer.rotate90Clockwise($0) }
            },
            onFlipH: { [weak self] in
                self?.applyImageTransform { AnnotationRenderer.flipHorizontal($0) }
            },
            onFlipV: { [weak self] in
                self?.applyImageTransform { AnnotationRenderer.flipVertical($0) }
            },
            onApplyCrop: { [weak self] in
                self?.applyCropSelection()
            },
            onResizeHalf: { [weak self] in
                self?.applyImageTransform { img in
                    AnnotationRenderer.resize(img, toWidth: max(64, img.width / 2), height: max(64, img.height / 2))
                }
            },
            onSavePreset: { [weak self] preset in
                guard let self else { return }
                self.settings.annotationPresets.append(preset)
                state.presets = self.settings.annotationPresets
            },
            onDeletePreset: { [weak self] id in
                guard let self else { return }
                self.settings.annotationPresets.removeAll { $0.id == id }
                state.presets = self.settings.annotationPresets
            },
            onToggleToolLock: { [weak self] locked in
                self?.settings.annotationToolLocked = locked
            },
            onPin: { [weak self] in
                guard let self, let canvas = self.canvasView, let final = canvas.renderFinalImage() else { return }
                self.persistProjectIfNeeded(canvas: canvas)
                self.close()
                self.onPinImage?(final)
            },
            onSave: { [weak self] in
                guard let self, let canvas = self.canvasView, let final = canvas.renderFinalImage() else { return }
                self.persistProjectIfNeeded(canvas: canvas)
                self.onSaveImage?(final)
            },
            onCancel: { [weak self] in
                if let self, let canvas = self.canvasView {
                    self.persistProjectIfNeeded(canvas: canvas)
                }
                self?.close()
            },
            onCopyDone: { [weak self] in
                guard let self, let canvas = self.canvasView, let final = canvas.renderFinalImage() else { return }
                self.persistProjectIfNeeded(canvas: canvas)
                self.close()
                if self.settings.screenshotPlaySound {
                    ScreenCaptureService.playShutterSound()
                }
                self.onCopyImage?(final)
            }
        )

        let toolbarHost = NSHostingView(rootView: toolbar.padding(.horizontal, 14).padding(.vertical, 8))
        toolbarHost.wantsLayer = true
        toolbarHost.layer?.contentsScale = scale
        let fitted = toolbarHost.fittingSize
        let barW = max(760, fitted.width).rounded(.up)
        let barH = max(112, fitted.height + 10).rounded(.up)
        toolbarHost.frame = CGRect(x: ((winW - barW) / 2).rounded(), y: 8, width: barW, height: barH)
        toolbarHost.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
        container.addSubview(toolbarHost)

        let win = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: winW, height: winH),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = title ?? L10n.string("shot.editor.title", language: lang)
        win.contentView = container
        win.minSize = NSSize(width: 720, height: 380)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.center()
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(canvas)
        NSApp.activate(ignoringOtherApps: true)

        self.window = win
    }

    private func computeLogicalCanvasSize(for image: CGImage, visibleFrame: CGRect, scale: CGFloat) -> CGSize {
        let naturalW = CGFloat(image.width) / scale
        let naturalH = CGFloat(image.height) / scale
        let maxCanvasW = min(980, visibleFrame.width * 0.78)
        let displayScale = naturalW > maxCanvasW ? (maxCanvasW / naturalW) : 1.0
        return CGSize(
            width: max(220, (naturalW * displayScale).rounded()),
            height: max(120, (naturalH * displayScale).rounded())
        )
    }

    private func relayoutCanvasWithBackground(_ bg: ScreenshotBackgroundSettings) {
        guard let canvas = canvasView, let wrapper = wrapperView, let scroll = scrollView else { return }
        let canvasSize = canvas.bounds.size
        let pad: CGFloat = bg.isEnabled ? max(16, bg.padding * 0.6) : 20
        let docW = max(scroll.bounds.width, canvasSize.width + pad * 2)
        let docH = max(scroll.bounds.height, canvasSize.height + pad * 2)
        wrapper.frame = CGRect(x: 0, y: 0, width: docW, height: docH)
        wrapper.backgroundSettings = bg
        wrapper.needsDisplay = true

        canvas.frame = CGRect(
            x: ((docW - canvasSize.width) * 0.5).rounded(),
            y: ((docH - canvasSize.height) * 0.5).rounded(),
            width: canvasSize.width,
            height: canvasSize.height
        )
        canvas.wantsLayer = true
        canvas.layer?.cornerRadius = bg.isEnabled ? min(bg.cornerRadius * 0.75, 24) : 0
        canvas.layer?.masksToBounds = bg.isEnabled && bg.cornerRadius > 0
        canvas.layer?.shadowColor = NSColor.black.cgColor
        canvas.layer?.shadowOpacity = bg.isEnabled ? 0.42 : 0.45
        canvas.layer?.shadowRadius = bg.isEnabled ? min(bg.shadowRadius * 0.65, 28) : 10
        canvas.layer?.shadowOffset = CGSize(width: 0, height: -3)
    }

    private func applyCropSelection() {
        guard let canvas = canvasView else { return }
        guard let pxRect = canvas.cropPixelRect(),
              let flattened = canvas.renderFinalImage(includeBackground: false),
              let cropped = flattened.cropping(to: pxRect) else {
            canvas.state.isCropping = false
            return
        }
        let screen = window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let newSize = computeLogicalCanvasSize(for: cropped, visibleFrame: visibleFrame, scale: currentScale)
        canvas.replaceBaseImage(cropped, newLogicalSize: newSize, clearAnnotations: true)
        canvas.state.isCropping = false
        dimBadge?.stringValue = "\(cropped.width) × \(cropped.height) px"
        relayoutCanvasWithBackground(canvas.state.backgroundSettings)
    }

    private func applyImageTransform(_ transform: (CGImage) -> CGImage?) {
        guard let canvas = canvasView,
              let flattened = canvas.renderFinalImage(includeBackground: false),
              let transformed = transform(flattened) else {
            return
        }
        let screen = window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let newSize = computeLogicalCanvasSize(for: transformed, visibleFrame: visibleFrame, scale: currentScale)
        canvas.replaceBaseImage(transformed, newLogicalSize: newSize, clearAnnotations: true)
        dimBadge?.stringValue = "\(transformed.width) × \(transformed.height) px"
        relayoutCanvasWithBackground(canvas.state.backgroundSettings)
    }

    public func close() {
        cancellables.removeAll()
        window?.orderOut(nil)
        window?.close()
        window = nil
        canvasView = nil
        scrollView = nil
        wrapperView = nil
        dimBadge = nil
    }

    public func windowWillClose(_ notification: Notification) {
        if let canvas = canvasView {
            persistProjectIfNeeded(canvas: canvas)
        }
        cancellables.removeAll()
        window = nil
        canvasView = nil
        scrollView = nil
        wrapperView = nil
        dimBadge = nil
    }

    private func persistProjectIfNeeded(canvas: AnnotationCanvasView) {
        guard !canvas.state.annotations.isEmpty else { return }
        onSaveAnnotationProject?(currentProjectID, currentTitle, canvas.baseImage, canvas.state.annotations)
    }
}

private final class FlippedCanvasWrapper: NSView {
    override var isFlipped: Bool { true }
    var backgroundSettings: ScreenshotBackgroundSettings = .default

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        guard backgroundSettings.isEnabled else {
            ctx.setFillColor(CGColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1.0))
            ctx.fill(dirtyRect)
            return
        }

        switch backgroundSettings.preset {
        case .none:
            ctx.setFillColor(CGColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1.0))
            ctx.fill(bounds)
        case .transparent:
            let tile: CGFloat = 14
            ctx.setFillColor(CGColor(gray: 0.92, alpha: 1.0))
            ctx.fill(bounds)
            ctx.setFillColor(CGColor(gray: 0.78, alpha: 1.0))
            var y: CGFloat = 0
            while y < bounds.height {
                var x: CGFloat = (Int(y / tile) % 2 == 0) ? 0 : tile
                while x < bounds.width {
                    ctx.fill(CGRect(x: x, y: y, width: tile, height: tile))
                    x += tile * 2
                }
                y += tile
            }
        case .solid:
            ctx.setFillColor(backgroundSettings.customSolidColor.cgColor)
            ctx.fill(bounds)
        default:
            if let g = backgroundSettings.preset.gradientColors,
               let grad = CGGradient(
                   colorsSpace: CGColorSpaceCreateDeviceRGB(),
                   colors: [g.start.cgColor, g.end.cgColor] as CFArray,
                   locations: [0.0, 1.0]
               ) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: bounds.width, y: bounds.height),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
        }
    }
}
