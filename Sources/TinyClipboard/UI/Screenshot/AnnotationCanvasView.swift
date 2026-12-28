import AppKit
import Combine
import CoreGraphics
import Foundation
import TinyClipboardCore

/// Reusable flipped AppKit view for drawing, selecting, dragging, snapping, crop-selecting,
/// sticker pasting, and inline text-editing annotations over a captured `CGImage`.
@MainActor
public final class AnnotationCanvasView: NSView, NSTextViewDelegate {
    public private(set) var baseImage: CGImage
    public let state: AnnotationSessionState
    public let renderer = AnnotationRenderer()

    private var activeDraft: AnnotationItem?
    private var draggingAnnotationID: UUID?
    private var draggingOriginalItem: AnnotationItem?
    private var dragStartPoint: CGPoint = .zero
    private var didPushUndoForDrag = false
    private var activeSnapGuides: [AnnotationSnapGuide] = []

    // Interactive Crop mode inside editor
    public var isCropMode: Bool = false {
        didSet {
            cropSelection = nil
            cropDragStart = nil
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }
    public private(set) var cropSelection: CGRect?
    private var cropDragStart: CGPoint?
    public var onCropChanged: ((CGRect?) -> Void)?

    private var inlineTextView: NSTextView?
    private var inlineTextOrigin: CGPoint = .zero
    private var editingExistingTextID: UUID?

    private var cancellables: Set<AnyCancellable> = []

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public init(baseImage: CGImage, state: AnnotationSessionState, logicalSize: CGSize) {
        self.baseImage = baseImage
        self.state = state
        super.init(frame: CGRect(origin: .zero, size: logicalSize))
        self.wantsLayer = true

        state.$annotations
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.needsDisplay = true }
            .store(in: &cancellables)

        state.$selectedID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.needsDisplay = true }
            .store(in: &cancellables)

        state.$tool
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newTool in
                guard let self else { return }
                if newTool != .text {
                    self.commitInlineTextIfNeeded()
                }
                self.window?.invalidateCursorRects(for: self)
            }
            .store(in: &cancellables)

        state.$isCropping
            .receive(on: DispatchQueue.main)
            .sink { [weak self] cropping in
                self?.isCropMode = cropping
            }
            .store(in: &cancellables)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Replaces the canvas base image (used for Crop / Rotate / Flip / Resize inside editor).
    public func replaceBaseImage(_ newImage: CGImage, newLogicalSize: CGSize, clearAnnotations: Bool = false) {
        commitInlineTextIfNeeded()
        baseImage = newImage
        renderer.invalidateCache()
        setFrameSize(newLogicalSize)
        if clearAnnotations {
            state.loadInitialAnnotations([])
        }
        needsDisplay = true
    }

    /// Inserts an image sticker centered on the canvas (from file picker or Cmd+V paste).
    public func insertImageSticker(_ cgImage: CGImage) {
        guard let pngData = ScreenCaptureService.pngData(from: cgImage) else { return }
        let maxDim = min(bounds.width, bounds.height) * 0.45
        let aspect = CGFloat(cgImage.width) / max(1, CGFloat(cgImage.height))
        let w = min(maxDim, CGFloat(cgImage.width))
        let h = w / max(0.05, aspect)
        let origin = CGPoint(x: (bounds.width - w) * 0.5, y: (bounds.height - h) * 0.5)
        let item = AnnotationItem(
            tool: .image,
            startPoint: origin,
            endPoint: CGPoint(x: origin.x + w, y: origin.y + h),
            imagePNGData: pngData
        )
        state.add(item)
        state.selectedID = item.id
        needsDisplay = true
    }

    /// Renders composite annotations (and optional procedural background beautification).
    public func renderFinalImage(includeBackground: Bool = true) -> CGImage? {
        commitInlineTextIfNeeded()
        guard let annotated = renderer.renderCompositeImage(
            baseImage: baseImage,
            annotations: state.annotations,
            logicalCanvasSize: bounds.size
        ) else {
            return nil
        }
        if includeBackground && state.backgroundSettings.isEnabled {
            return AnnotationRenderer.renderWithBackground(
                image: annotated,
                settings: state.backgroundSettings
            ) ?? annotated
        }
        return annotated
    }

    /// Returns the pixel rect in `baseImage` coordinates for the current interactive crop selection.
    public func cropPixelRect() -> CGRect? {
        guard let sel = cropSelection, sel.width >= 8, sel.height >= 8 else { return nil }
        let scaleX = CGFloat(baseImage.width) / max(1, bounds.width)
        let scaleY = CGFloat(baseImage.height) / max(1, bounds.height)
        let pxRect = CGRect(
            x: (sel.origin.x * scaleX).rounded(),
            y: (sel.origin.y * scaleY).rounded(),
            width: (sel.width * scaleX).rounded(),
            height: (sel.height * scaleY).rounded()
        ).intersection(CGRect(x: 0, y: 0, width: baseImage.width, height: baseImage.height))
        return (pxRect.width >= 8 && pxRect.height >= 8) ? pxRect : nil
    }

    public override func resetCursorRects() {
        let cursor: NSCursor
        if isCropMode {
            cursor = .crosshair
        } else {
            switch state.tool {
            case .select: cursor = .arrow
            case .text: cursor = .iBeam
            default: cursor = .crosshair
            }
        }
        addCursorRect(bounds, cursor: cursor)
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(baseImage, in: bounds)
        ctx.restoreGState()

        renderer.drawAnnotations(
            state.annotations,
            activeDraft: activeDraft,
            selectedID: state.selectedID,
            baseImage: baseImage,
            in: ctx,
            canvasSize: bounds.size
        )

        // Alignment snap guides while dragging an annotation
        if !activeSnapGuides.isEmpty {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.systemPink.withAlphaComponent(0.92).cgColor)
            ctx.setLineWidth(1.0)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            for guide in activeSnapGuides {
                switch guide.axis {
                case .vertical:
                    ctx.move(to: CGPoint(x: guide.position, y: 0))
                    ctx.addLine(to: CGPoint(x: guide.position, y: bounds.height))
                case .horizontal:
                    ctx.move(to: CGPoint(x: 0, y: guide.position))
                    ctx.addLine(to: CGPoint(x: bounds.width, y: guide.position))
                }
            }
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Interactive Crop overlay
        if isCropMode {
            ctx.saveGState()
            let mask = CGMutablePath()
            mask.addRect(bounds)
            if let sel = cropSelection, sel.width > 1, sel.height > 1 {
                mask.addRect(sel)
            }
            ctx.addPath(mask)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.48))
            ctx.fillPath(using: .evenOdd)

            if let sel = cropSelection, sel.width > 1, sel.height > 1 {
                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.setLineWidth(1.75)
                ctx.stroke(sel)

                // Rule of thirds guide lines
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor)
                ctx.setLineWidth(0.75)
                for i in 1...2 {
                    let gx = sel.minX + sel.width * CGFloat(i) / 3.0
                    let gy = sel.minY + sel.height * CGFloat(i) / 3.0
                    ctx.move(to: CGPoint(x: gx, y: sel.minY))
                    ctx.addLine(to: CGPoint(x: gx, y: sel.maxY))
                    ctx.move(to: CGPoint(x: sel.minX, y: gy))
                    ctx.addLine(to: CGPoint(x: sel.maxX, y: gy))
                }
                ctx.strokePath()
            }
            ctx.restoreGState()
        }
    }

    // MARK: - Pointer Handling

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }

        if isCropMode {
            cropDragStart = point
            cropSelection = CGRect(origin: point, size: .zero)
            onCropChanged?(nil)
            needsDisplay = true
            return
        }

        if state.tool != .text {
            commitInlineTextIfNeeded()
        }

        if state.tool != .pen && state.tool != .highlighter && state.tool != .mosaic {
            if let hit = state.annotations.reversed().first(where: { $0.hitTest(point: point) }) {
                state.selectedID = hit.id
                if event.clickCount == 2 && hit.tool == .text {
                    beginInlineTextEdit(at: hit.startPoint, existing: hit)
                    return
                }
                draggingAnnotationID = hit.id
                draggingOriginalItem = hit
                dragStartPoint = point
                didPushUndoForDrag = false
                activeSnapGuides = []
                needsDisplay = true
                return
            }
        }

        switch state.tool {
        case .select:
            state.selectedID = nil
            needsDisplay = true

        case .text:
            if inlineTextView != nil {
                commitInlineTextIfNeeded()
                return
            }
            beginInlineTextEdit(at: point, existing: nil)

        case .step:
            let stepItem = AnnotationItem(
                tool: .step,
                startPoint: point,
                endPoint: point,
                color: state.color,
                lineWidth: state.lineWidth.rawValue,
                stepNumber: state.nextStepNumber
            )
            state.add(stepItem)
            state.selectedID = stepItem.id

        case .emoji:
            let emojiItem = AnnotationItem(
                tool: .emoji,
                startPoint: point,
                endPoint: point,
                text: state.selectedEmoji,
                fontSize: state.fontSize
            )
            state.add(emojiItem)
            state.selectedID = emojiItem.id

        case .image:
            // Clicking canvas with Image tool opens a quick sticker picker
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.png, .jpeg, .heic, .webP, .tiff]
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            if panel.runModal() == .OK,
               let url = panel.url,
               let cg = VisionOCRService.loadCGImage(from: url) {
                insertImageSticker(cg)
            }

        case .pen, .highlighter, .mosaic:
            dragStartPoint = point
            activeDraft = AnnotationItem(
                tool: state.tool,
                startPoint: point,
                endPoint: point,
                points: [point],
                color: state.color,
                lineWidth: state.lineWidth.rawValue,
                isFilled: state.isFilled,
                mosaicStyle: state.mosaicStyle,
                arrowStyle: state.arrowStyle,
                textStyle: state.textStyle
            )
            needsDisplay = true

        case .rect, .ellipse, .arrow, .line, .spotlight:
            dragStartPoint = point
            activeDraft = AnnotationItem(
                tool: state.tool,
                startPoint: point,
                endPoint: point,
                color: state.color,
                lineWidth: state.lineWidth.rawValue,
                isFilled: state.isFilled,
                mosaicStyle: state.mosaicStyle,
                arrowStyle: state.arrowStyle,
                textStyle: state.textStyle
            )
            needsDisplay = true
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        let point = clampedPoint(convert(event.locationInWindow, from: nil))

        if isCropMode, let start = cropDragStart {
            cropSelection = CGRect(
                x: min(start.x, point.x),
                y: min(start.y, point.y),
                width: abs(point.x - start.x),
                height: abs(point.y - start.y)
            )
            onCropChanged?(cropSelection)
            needsDisplay = true
            return
        }

        if let id = draggingAnnotationID, let original = draggingOriginalItem {
            NSCursor.closedHand.set()
            let rawDX = point.x - dragStartPoint.x
            let rawDY = point.y - dragStartPoint.y
            if !didPushUndoForDrag && (abs(rawDX) > 1.5 || abs(rawDY) > 1.5) {
                state.pushSnapshotForUndo()
                didPushUndoForDrag = true
            }
            if didPushUndoForDrag {
                let candidate = original.translated(by: CGPoint(x: rawDX, y: rawDY))
                let otherBoxes = state.annotations.filter { $0.id != id }.map(\.boundingBox)
                let snapRes = AnnotationSnapper.snap(
                    movingBox: candidate.boundingBox,
                    canvasSize: bounds.size,
                    otherBoxes: otherBoxes
                )
                activeSnapGuides = snapRes.guides
                let finalItem = original.translated(by: CGPoint(x: rawDX + snapRes.delta.x, y: rawDY + snapRes.delta.y))
                state.replace(id: id, with: finalItem, recordUndo: false)
            }
            return
        }

        guard var draft = activeDraft else { return }
        switch draft.tool {
        case .pen, .highlighter, .mosaic:
            if let last = draft.points.last, hypot(point.x - last.x, point.y - last.y) >= 2.0 {
                draft.points.append(point)
                draft.endPoint = point
            }
        default:
            draft.endPoint = point
        }
        activeDraft = draft
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        if isCropMode {
            cropDragStart = nil
            if let sel = cropSelection, sel.width < 8 || sel.height < 8 {
                cropSelection = nil
            }
            onCropChanged?(cropSelection)
            needsDisplay = true
            return
        }

        if draggingAnnotationID != nil {
            draggingAnnotationID = nil
            draggingOriginalItem = nil
            didPushUndoForDrag = false
            activeSnapGuides = []
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
            return
        }

        guard let draft = activeDraft else { return }
        activeDraft = nil

        let shouldCommit: Bool
        switch draft.tool {
        case .rect, .ellipse, .spotlight:
            let r = draft.normalizedRect
            shouldCommit = r.width >= 3 || r.height >= 3
        case .arrow, .line:
            shouldCommit = hypot(draft.endPoint.x - draft.startPoint.x, draft.endPoint.y - draft.startPoint.y) >= 4
        case .pen, .highlighter, .mosaic:
            shouldCommit = !draft.points.isEmpty
        case .text, .step, .select, .emoji, .image:
            shouldCommit = false
        }

        if shouldCommit {
            state.add(draft)
            if !state.toolLocked && draft.tool != .step {
                state.selectedID = draft.id
                state.tool = .select
            }
        }
        needsDisplay = true
    }

    // MARK: - Inline Text Editor

    private func beginInlineTextEdit(at origin: CGPoint, existing: AnnotationItem?) {
        commitInlineTextIfNeeded()

        inlineTextOrigin = origin
        editingExistingTextID = existing?.id

        let fontSize = existing?.fontSize ?? state.fontSize
        let color = existing?.color ?? state.color
        let nsColor = NSColor(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)

        let tvWidth: CGFloat = max(140, min(320, bounds.width - origin.x - 10))
        let tvHeight: CGFloat = max(fontSize * 1.6, 34)
        let tv = NSTextView(frame: CGRect(x: origin.x, y: origin.y, width: tvWidth, height: tvHeight))
        tv.isRichText = false
        tv.drawsBackground = true
        tv.backgroundColor = NSColor.black.withAlphaComponent(0.28)
        tv.textColor = nsColor
        tv.insertionPointColor = nsColor
        tv.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = true
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainerInset = NSSize(width: 4, height: 2)
        tv.wantsLayer = true
        tv.layer?.cornerRadius = 4
        tv.layer?.borderWidth = 1.2
        tv.layer?.borderColor = NSColor.controlAccentColor.cgColor
        tv.string = existing?.text ?? ""
        tv.delegate = self

        addSubview(tv)
        window?.makeFirstResponder(tv)
        self.inlineTextView = tv
    }

    public func commitInlineTextIfNeeded() {
        guard let tv = inlineTextView else { return }
        let content = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingID = editingExistingTextID
        let origin = inlineTextOrigin

        tv.removeFromSuperview()
        inlineTextView = nil
        editingExistingTextID = nil

        if let existingID {
            if content.isEmpty {
                state.selectedID = existingID
                state.deleteSelected()
            } else if let idx = state.annotations.firstIndex(where: { $0.id == existingID }) {
                var updated = state.annotations[idx]
                updated.text = content
                updated.color = state.color
                updated.fontSize = state.fontSize
                updated.textStyle = state.textStyle
                state.replace(id: existingID, with: updated, recordUndo: true)
            }
        } else if !content.isEmpty {
            let item = AnnotationItem(
                tool: .text,
                startPoint: origin,
                endPoint: origin,
                color: state.color,
                textStyle: state.textStyle,
                text: content,
                fontSize: state.fontSize
            )
            state.add(item)
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            textView.removeFromSuperview()
            inlineTextView = nil
            editingExistingTextID = nil
            window?.makeFirstResponder(self)
            needsDisplay = true
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)),
           !(NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false) {
            commitInlineTextIfNeeded()
            return true
        }
        return false
    }

    public func textDidEndEditing(_ notification: Notification) {
        commitInlineTextIfNeeded()
    }

    public func textDidChange(_ notification: Notification) {
        guard let tv = inlineTextView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let newW = max(120, used.width + 18)
        let newH = max(tv.font?.pointSize ?? 20 * 1.5, used.height + 10)
        tv.frame.size = NSSize(width: min(newW, bounds.width - tv.frame.origin.x - 4), height: newH)
    }

    // MARK: - Keyboard Shortcuts

    public override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])

        if flags.contains(.command) && (event.keyCode == 6 || event.charactersIgnoringModifiers?.lowercased() == "z") {
            if flags.contains(.shift) {
                state.redo()
            } else {
                state.undo()
            }
            return
        }

        // Cmd+V pastes an image sticker directly onto the canvas
        if flags.contains(.command) && (event.keyCode == 9 || event.charactersIgnoringModifiers?.lowercased() == "v") {
            if let nsImg = NSImage(pasteboard: NSPasteboard.general),
               let cg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                insertImageSticker(cg)
                return
            }
        }

        if event.keyCode == 51 || event.keyCode == 117 {
            if state.selectedID != nil {
                state.deleteSelected()
                return
            }
        }

        if flags.isEmpty {
            switch event.keyCode {
            case 9: state.tool = .select; return     // V
            case 18, 15: state.tool = .rect; return  // 1 / R
            case 19, 31: state.tool = .ellipse; return // 2 / O
            case 20, 0: state.tool = .arrow; return  // 3 / A
            case 21, 37: state.tool = .line; return  // 4 / L
            case 23, 35: state.tool = .pen; return   // 5 / P
            case 22, 4: state.tool = .highlighter; return // 6 / H
            case 26, 46: state.tool = .mosaic; return // 7 / M
            case 28, 17: state.tool = .text; return  // 8 / T
            case 25, 45: state.tool = .step; return  // 9 / N
            case 29: state.tool = .spotlight; return // 0
            case 14: state.tool = .emoji; return     // E
            case 34: state.tool = .image; return     // I
            default: break
            }
        }

        super.keyDown(with: event)
    }

    private func clampedPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(
            x: max(0, min(bounds.width, p.x)),
            y: max(0, min(bounds.height, p.y))
        )
    }
}
