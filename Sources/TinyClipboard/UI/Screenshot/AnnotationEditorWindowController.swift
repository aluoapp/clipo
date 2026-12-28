import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import TinyClipboardCore

/// Standalone scrollable annotation editor window used for:
/// 1. Reviewing & annotating long stitched scrolling screenshots
/// 2. Annotating/editing existing image items from Clipo clipboard history
@MainActor
public final class AnnotationEditorWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var canvasView: AnnotationCanvasView?
    private var currentProjectID: UUID = UUID()
    private var currentTitle: String = ""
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
        self.currentProjectID = projectID
        let lang = settings.resolvedLanguage
        self.currentTitle = title ?? L10n.string("shot.editor.title", language: lang)
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let scale = max(1.0, screen?.backingScaleFactor ?? 2.0)

        let naturalW = CGFloat(image.width) / scale
        let naturalH = CGFloat(image.height) / scale

        // Fit width nicely inside screen while preserving full vertical scrolling for long screenshots
        let maxCanvasW = min(980, visibleFrame.width * 0.78)
        let displayScale = naturalW > maxCanvasW ? (maxCanvasW / naturalW) : 1.0
        let canvasSize = CGSize(
            width: max(220, (naturalW * displayScale).rounded()),
            height: max(120, (naturalH * displayScale).rounded())
        )

        let toolbarReserveH: CGFloat = 118
        let winW = max(620, min(visibleFrame.width - 80, canvasSize.width + 48))
        let winH = max(360, min(visibleFrame.height - 60, canvasSize.height + toolbarReserveH + 40))

        let state = AnnotationSessionState(initialTool: .arrow)
        if !initialAnnotations.isEmpty {
            state.loadInitialAnnotations(initialAnnotations)
        }
        let canvas = AnnotationCanvasView(baseImage: image, state: state, logicalSize: canvasSize)
        self.canvasView = canvas

        let container = NSView(frame: CGRect(x: 0, y: 0, width: winW, height: winH))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1.0).cgColor

        // Scrollable canvas area with dark matte backdrop
        let scrollView = NSScrollView(frame: CGRect(x: 0, y: toolbarReserveH, width: winW, height: winH - toolbarReserveH))
        scrollView.autoresizingMask = [.width, .height]
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1.0)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        // Centering clip document wrapper
        let docW = max(winW - 24, canvasSize.width + 32)
        let docH = max(winH - toolbarReserveH - 20, canvasSize.height + 32)
        let wrapper = FlippedCanvasWrapper(frame: CGRect(x: 0, y: 0, width: docW, height: docH))
        canvas.frame = CGRect(
            x: (docW - canvasSize.width) / 2,
            y: (docH - canvasSize.height) / 2,
            width: canvasSize.width,
            height: canvasSize.height
        )
        canvas.wantsLayer = true
        canvas.layer?.shadowColor = NSColor.black.cgColor
        canvas.layer?.shadowOpacity = 0.45
        canvas.layer?.shadowRadius = 10
        canvas.layer?.shadowOffset = CGSize(width: 0, height: -2)
        wrapper.addSubview(canvas)
        scrollView.documentView = wrapper

        // Scroll to top of long screenshot initially
        if let docView = scrollView.documentView {
            docView.scroll(CGPoint(x: 0, y: 0))
        }

        container.addSubview(scrollView)

        // Bottom info + Annotation toolbar
        let dimBadge = NSTextField(labelWithString: "\(image.width) × \(image.height) px")
        dimBadge.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        dimBadge.textColor = NSColor.white.withAlphaComponent(0.55)
        dimBadge.frame = CGRect(x: 14, y: 8, width: 160, height: 16)
        dimBadge.autoresizingMask = [.maxXMargin, .maxYMargin]
        container.addSubview(dimBadge)

        let toolbar = AnnotationToolbarView(
            state: state,
            language: lang,
            showScrollCaptureButton: false,
            onOCR: { [weak self] in
                guard let self, let final = self.canvasView?.renderFinalImage() else { return }
                self.onOCRImage?(final)
            },
            onQR: { [weak self] in
                guard let self, let final = self.canvasView?.renderFinalImage() else { return }
                self.onQRImage?(final)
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
        let barW = max(720, fitted.width).rounded(.up)
        let barH = max(100, fitted.height + 10).rounded(.up)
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
        win.minSize = NSSize(width: 600, height: 340)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.center()
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(canvas)
        NSApp.activate(ignoringOtherApps: true)

        self.window = win
    }

    public func close() {
        window?.orderOut(nil)
        window?.close()
        window = nil
        canvasView = nil
    }

    public func windowWillClose(_ notification: Notification) {
        if let canvas = canvasView {
            persistProjectIfNeeded(canvas: canvas)
        }
        window = nil
        canvasView = nil
    }

    private func persistProjectIfNeeded(canvas: AnnotationCanvasView) {
        guard !canvas.state.annotations.isEmpty else { return }
        onSaveAnnotationProject?(currentProjectID, currentTitle, canvas.baseImage, canvas.state.annotations)
    }
}

private final class FlippedCanvasWrapper: NSView {
    override var isFlipped: Bool { true }
}
