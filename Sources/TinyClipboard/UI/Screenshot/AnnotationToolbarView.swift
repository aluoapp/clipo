import AppKit
import SwiftUI
import TinyClipboardCore

@MainActor
public final class AnnotationSessionState: ObservableObject {
    public static let emojiPalette: [String] = ["👍", "❤️", "🔥", "🎉", "✅", "❌", "⚠️", "💡", "👀", "🚀", "📌", "⭐"]

    @Published public var tool: AnnotationTool = .arrow
    @Published public var color: AnnotationColor = .red
    @Published public var lineWidth: AnnotationLineWidth = .medium
    @Published public var isFilled: Bool = false
    @Published public var mosaicStyle: MosaicStyle = .pixelate
    @Published public var arrowStyle: ArrowStyle = .standard
    @Published public var textStyle: TextStyle = .standard
    @Published public var selectedEmoji: String = "👍"
    @Published public var fontSize: CGFloat = 20
    @Published public var toolLocked: Bool = true
    @Published public var isCropping: Bool = false
    @Published public var showBackgroundPanel: Bool = false
    @Published public var backgroundSettings: ScreenshotBackgroundSettings = .default
    @Published public var presets: [AnnotationPreset] = []

    @Published public private(set) var annotations: [AnnotationItem] = []
    @Published public var selectedID: UUID?
    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false
    @Published public var nextStepNumber: Int = 1
    @Published public var hoveredToolbarKey: String? = nil
    @Published public var hoveredTooltipText: String? = nil
    @Published public var hoveredTooltipMidX: CGFloat? = nil
    var toolbarItemMidX: [String: CGFloat] = [:]

    public func setHovered(_ key: String, tooltip: String?) {
        hoveredToolbarKey = key
        if let tooltip, !tooltip.isEmpty {
            hoveredTooltipText = tooltip
            hoveredTooltipMidX = toolbarItemMidX[key]
        } else {
            hoveredTooltipText = nil
            hoveredTooltipMidX = nil
        }
    }

    public func clearHovered(_ key: String) {
        if hoveredToolbarKey == key {
            hoveredToolbarKey = nil
            hoveredTooltipText = nil
            hoveredTooltipMidX = nil
        }
    }

    private var undoStack: [[AnnotationItem]] = []
    private var redoStack: [[AnnotationItem]] = []

    public init(initialTool: AnnotationTool = .rect) {
        self.tool = initialTool
    }

    public func loadInitialAnnotations(_ items: [AnnotationItem]) {
        annotations = items
        undoStack.removeAll()
        redoStack.removeAll()
        selectedID = nil
        let maxStep = items.filter { $0.tool == .step }.map(\.stepNumber).max() ?? 0
        nextStepNumber = maxStep + 1
        syncUndoFlags()
    }

    public func pushSnapshotForUndo() {
        undoStack.append(annotations)
        if undoStack.count > 60 {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
        syncUndoFlags()
    }

    public func add(_ item: AnnotationItem) {
        pushSnapshotForUndo()
        annotations.append(item)
        if item.tool == .step {
            nextStepNumber = max(nextStepNumber, item.stepNumber + 1)
        }
    }

    public func replace(id: UUID, with updated: AnnotationItem, recordUndo: Bool = false) {
        guard let idx = annotations.firstIndex(where: { $0.id == id }) else { return }
        if recordUndo {
            pushSnapshotForUndo()
        }
        annotations[idx] = updated
    }

    public func deleteSelected() {
        guard let selectedID else { return }
        let removedWasStep = annotations.first(where: { $0.id == selectedID })?.tool == .step
        pushSnapshotForUndo()
        annotations.removeAll { $0.id == selectedID }
        self.selectedID = nil
        if removedWasStep {
            renumberStepsAfterMutation()
        }
    }

    public func renumberStepsContinuously(recordUndo: Bool = true) {
        let stepIndices = annotations.indices.filter { annotations[$0].tool == .step }
        guard !stepIndices.isEmpty else {
            nextStepNumber = 1
            return
        }
        let sorted = stepIndices.sorted { lhs, rhs in
            if annotations[lhs].stepNumber != annotations[rhs].stepNumber {
                return annotations[lhs].stepNumber < annotations[rhs].stepNumber
            }
            return lhs < rhs
        }
        let needsChange = sorted.enumerated().contains { offset, idx in
            annotations[idx].stepNumber != offset + 1
        }
        if needsChange && recordUndo {
            pushSnapshotForUndo()
        }
        for (offset, idx) in sorted.enumerated() {
            annotations[idx].stepNumber = offset + 1
        }
        nextStepNumber = sorted.count + 1
    }

    public func resetNextStepToOne() {
        nextStepNumber = 1
    }

    private func renumberStepsAfterMutation() {
        let stepIndices = annotations.indices.filter { annotations[$0].tool == .step }
        let sorted = stepIndices.sorted { lhs, rhs in
            if annotations[lhs].stepNumber != annotations[rhs].stepNumber {
                return annotations[lhs].stepNumber < annotations[rhs].stepNumber
            }
            return lhs < rhs
        }
        for (offset, idx) in sorted.enumerated() {
            annotations[idx].stepNumber = offset + 1
        }
        nextStepNumber = sorted.count + 1
    }

    private func syncNextStepNumberFromAnnotations() {
        let maxStep = annotations.filter { $0.tool == .step }.map(\.stepNumber).max() ?? 0
        nextStepNumber = maxStep + 1
    }

    public func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(annotations)
        annotations = previous
        if let sid = selectedID, !annotations.contains(where: { $0.id == sid }) {
            selectedID = nil
        }
        syncNextStepNumberFromAnnotations()
        syncUndoFlags()
    }

    public func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(annotations)
        annotations = next
        syncNextStepNumberFromAnnotations()
        syncUndoFlags()
    }

    public func applyColorToSelectionIfNeeded(_ newColor: AnnotationColor) {
        color = newColor
        guard let selectedID, let idx = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        var item = annotations[idx]
        if item.tool.supportsStrokeColor {
            pushSnapshotForUndo()
            item.color = newColor
            annotations[idx] = item
        }
    }

    public func applyLineWidthToSelectionIfNeeded(_ newWidth: AnnotationLineWidth) {
        lineWidth = newWidth
        guard let selectedID, let idx = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        var item = annotations[idx]
        if item.tool.supportsLineWidth {
            pushSnapshotForUndo()
            item.lineWidth = newWidth.rawValue
            annotations[idx] = item
        }
    }

    public func applyFillToSelectionIfNeeded(_ filled: Bool) {
        isFilled = filled
        guard let selectedID, let idx = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        var item = annotations[idx]
        if item.tool.supportsFillToggle {
            pushSnapshotForUndo()
            item.isFilled = filled
            annotations[idx] = item
        }
    }

    public func applyMosaicStyleToSelectionIfNeeded(_ style: MosaicStyle) {
        mosaicStyle = style
        guard let selectedID, let idx = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        var item = annotations[idx]
        if item.tool == .mosaic {
            pushSnapshotForUndo()
            item.mosaicStyle = style
            annotations[idx] = item
        }
    }

    public func applyArrowStyleToSelectionIfNeeded(_ style: ArrowStyle) {
        arrowStyle = style
        guard let selectedID, let idx = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        var item = annotations[idx]
        if item.tool == .arrow {
            pushSnapshotForUndo()
            item.arrowStyle = style
            annotations[idx] = item
        }
    }

    public func applyTextStyleToSelectionIfNeeded(_ style: TextStyle) {
        textStyle = style
        guard let selectedID, let idx = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        var item = annotations[idx]
        if item.tool == .text {
            pushSnapshotForUndo()
            item.textStyle = style
            annotations[idx] = item
        }
    }

    public func makeCurrentPreset(name: String) -> AnnotationPreset {
        AnnotationPreset(
            name: name,
            tool: tool,
            color: color,
            lineWidthRaw: lineWidth.rawValue,
            isFilled: isFilled,
            mosaicStyle: mosaicStyle,
            arrowStyle: arrowStyle,
            textStyle: textStyle,
            fontSize: fontSize
        )
    }

    public func applyPreset(_ preset: AnnotationPreset) {
        tool = preset.tool
        color = preset.color
        if let lw = AnnotationLineWidth(rawValue: preset.lineWidthRaw) {
            lineWidth = lw
        }
        isFilled = preset.isFilled
        mosaicStyle = preset.mosaicStyle
        arrowStyle = preset.arrowStyle
        textStyle = preset.textStyle
        fontSize = preset.fontSize
    }

    private func syncUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }
}

public struct AnnotationToolbarView: View {
    @ObservedObject var state: AnnotationSessionState
    let language: ResolvedLanguage
    let showScrollCaptureButton: Bool
    let showEditorTransformButtons: Bool
    let onToolSelected: ((AnnotationTool) -> Void)?
    let onStartScrollCapture: (() -> Void)?
    let onStartRecordMP4: (() -> Void)?
    let onStartRecordGIF: (() -> Void)?
    let onOCR: (() -> Void)?
    let onQR: (() -> Void)?
    let onRotate: (() -> Void)?
    let onFlipH: (() -> Void)?
    let onFlipV: (() -> Void)?
    let onApplyCrop: (() -> Void)?
    let onResizeHalf: (() -> Void)?
    let onSavePreset: ((AnnotationPreset) -> Void)?
    let onDeletePreset: ((UUID) -> Void)?
    let onToggleToolLock: ((Bool) -> Void)?
    let onPin: () -> Void
    let onSave: () -> Void
    let onCancel: () -> Void
    let onCopyDone: () -> Void

    public init(
        state: AnnotationSessionState,
        language: ResolvedLanguage,
        showScrollCaptureButton: Bool,
        showEditorTransformButtons: Bool = false,
        onToolSelected: ((AnnotationTool) -> Void)? = nil,
        onStartScrollCapture: (() -> Void)? = nil,
        onStartRecordMP4: (() -> Void)? = nil,
        onStartRecordGIF: (() -> Void)? = nil,
        onOCR: (() -> Void)? = nil,
        onQR: (() -> Void)? = nil,
        onRotate: (() -> Void)? = nil,
        onFlipH: (() -> Void)? = nil,
        onFlipV: (() -> Void)? = nil,
        onApplyCrop: (() -> Void)? = nil,
        onResizeHalf: (() -> Void)? = nil,
        onSavePreset: ((AnnotationPreset) -> Void)? = nil,
        onDeletePreset: ((UUID) -> Void)? = nil,
        onToggleToolLock: ((Bool) -> Void)? = nil,
        onPin: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onCopyDone: @escaping () -> Void
    ) {
        self.state = state
        self.language = language
        self.showScrollCaptureButton = showScrollCaptureButton
        self.showEditorTransformButtons = showEditorTransformButtons
        self.onToolSelected = onToolSelected
        self.onStartScrollCapture = onStartScrollCapture
        self.onStartRecordMP4 = onStartRecordMP4
        self.onStartRecordGIF = onStartRecordGIF
        self.onOCR = onOCR
        self.onQR = onQR
        self.onRotate = onRotate
        self.onFlipH = onFlipH
        self.onFlipV = onFlipV
        self.onApplyCrop = onApplyCrop
        self.onResizeHalf = onResizeHalf
        self.onSavePreset = onSavePreset
        self.onDeletePreset = onDeletePreset
        self.onToggleToolLock = onToggleToolLock
        self.onPin = onPin
        self.onSave = onSave
        self.onCancel = onCancel
        self.onCopyDone = onCopyDone
    }

    private func t(_ key: String) -> String {
        L10n.string(key, language: language)
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: 7) {
            mainBar
            if state.showBackgroundPanel {
                backgroundBar
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            } else if shouldShowStyleBar {
                styleBar
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
            // Reserve a fixed-height slot below the bar so instant hover tooltips
            // render directly inside the overlay window (above .screenSaver level)
            // with zero layout shift.
            Color.clear
                .frame(height: 26)
                .allowsHitTesting(false)
        }
        .coordinateSpace(name: "annotationToolbarRoot")
        .onPreferenceChange(ToolbarItemMidXPreferenceKey.self) { frames in
            state.toolbarItemMidX.merge(frames, uniquingKeysWith: { _, new in new })
            if let key = state.hoveredToolbarKey, let midX = state.toolbarItemMidX[key] {
                state.hoveredTooltipMidX = midX
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let text = state.hoveredTooltipText, !text.isEmpty {
                tooltipOverlay(text: text)
            }
        }
        .animation(.easeOut(duration: 0.12), value: shouldShowStyleBar)
        .animation(.easeOut(duration: 0.12), value: state.showBackgroundPanel)
        .animation(.easeOut(duration: 0.12), value: state.tool)
        .animation(.easeOut(duration: 0.08), value: state.hoveredTooltipText)
    }

    private func tooltipOverlay(text: String) -> some View {
        GeometryReader { proxy in
            let barW = max(1, proxy.size.width)
            let textW = (text as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium)
            ]).width
            let pillW = ceil(textW) + 20
            let safeHalfW = min(pillW / 2, barW / 2)
            let rawX = state.hoveredTooltipMidX ?? (barW / 2)
            let clampedX = max(safeHalfW, min(barW - safeHalfW, rawX))

            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color(red: 0.06, green: 0.07, blue: 0.09).opacity(0.92))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 2)
                .position(x: clampedX, y: 13)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
        }
        .frame(height: 26)
        .allowsHitTesting(false)
    }

    private var shouldShowStyleBar: Bool {
        state.tool != .select && state.tool != .image && state.tool != .spotlight
    }

    private var visibleTools: [AnnotationTool] {
        // Keep the live overlay toolbar compact; Emoji & Image stickers appear in the full editor.
        if showEditorTransformButtons {
            return AnnotationTool.allCases
        }
        return AnnotationTool.allCases.filter { $0 != .image }
    }

    private var mainBar: some View {
        HStack(spacing: 2) {
            HStack(spacing: 1) {
                ForEach(visibleTools) { tool in
                    toolButton(tool)
                }
            }

            barDivider

            HStack(spacing: 1) {
                ToolbarHoverIconButton(
                    state: state,
                    hoverKey: "tool_lock",
                    symbol: state.toolLocked ? "lock.fill" : "lock.open",
                    pointSize: 12.0,
                    isSelected: state.toolLocked,
                    disabled: false,
                    tint: Color.white.opacity(0.75),
                    hoverTint: .white,
                    hoverBackground: Color.white.opacity(0.14),
                    help: t("shot.tool.lock")
                ) {
                    state.toolLocked.toggle()
                    onToggleToolLock?(state.toolLocked)
                }

                actionIconButton(
                    symbol: "arrow.uturn.backward",
                    help: t("shot.tool.undo"),
                    disabled: !state.canUndo
                ) {
                    state.undo()
                }

                actionIconButton(
                    symbol: "arrow.uturn.forward",
                    help: t("shot.tool.redo"),
                    disabled: !state.canRedo
                ) {
                    state.redo()
                }
            }

            if showEditorTransformButtons {
                barDivider
                HStack(spacing: 1) {
                    ToolbarHoverIconButton(
                        state: state,
                        hoverKey: "bg_toggle",
                        symbol: "rectangle.inset.filled",
                        pointSize: 12.5,
                        isSelected: state.showBackgroundPanel || state.backgroundSettings.isEnabled,
                        disabled: false,
                        tint: Color.white.opacity(0.84),
                        hoverTint: .white,
                        hoverBackground: Color.white.opacity(0.14),
                        help: t("shot.bg.title")
                    ) {
                        state.showBackgroundPanel.toggle()
                    }

                    ToolbarHoverIconButton(
                        state: state,
                        hoverKey: "crop_toggle",
                        symbol: "crop",
                        pointSize: 12.5,
                        isSelected: state.isCropping,
                        disabled: false,
                        tint: Color.white.opacity(0.84),
                        hoverTint: .white,
                        hoverBackground: Color.white.opacity(0.14),
                        help: t("shot.action.crop")
                    ) {
                        if state.isCropping, let onApplyCrop {
                            onApplyCrop()
                        } else {
                            state.isCropping.toggle()
                        }
                    }

                    if let onRotate {
                        actionIconButton(symbol: "rotate.right", help: t("shot.action.rotate"), action: onRotate)
                    }
                    if let onFlipH {
                        actionIconButton(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: t("shot.action.flip_h"), action: onFlipH)
                    }
                    if let onFlipV {
                        actionIconButton(symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down", help: t("shot.action.flip_v"), action: onFlipV)
                    }
                    if let onResizeHalf {
                        actionIconButton(symbol: "arrow.down.right.and.arrow.up.left", help: t("shot.action.resize_half"), action: onResizeHalf)
                    }
                }
            }

            barDivider

            HStack(spacing: 1) {
                if showScrollCaptureButton, let onStartScrollCapture {
                    actionIconButton(
                        symbol: "arrow.up.and.down.text.horizontal",
                        help: t("shot.action.scroll_capture"),
                        action: onStartScrollCapture
                    )
                }

                if let onStartRecordMP4 {
                    actionIconButton(
                        symbol: "record.circle",
                        help: t("rec.toolbar.record_mp4"),
                        action: onStartRecordMP4
                    )
                }

                if let onStartRecordGIF {
                    actionIconButton(
                        symbol: "photo.on.rectangle.angled",
                        help: t("rec.toolbar.record_gif"),
                        action: onStartRecordGIF
                    )
                }

                if let onOCR {
                    actionIconButton(symbol: "text.viewfinder", help: t("action.ocr"), action: onOCR)
                }

                if let onQR {
                    actionIconButton(symbol: "qrcode.viewfinder", help: t("action.qr"), action: onQR)
                }

                actionIconButton(symbol: "pin", help: t("shot.action.pin"), action: onPin)
                actionIconButton(symbol: "square.and.arrow.down", help: t("shot.action.save"), action: onSave)

                actionIconButton(
                    symbol: "xmark",
                    help: t("shot.action.cancel"),
                    tint: Color.white.opacity(0.84),
                    hoverTint: Color(red: 1.0, green: 0.42, blue: 0.42),
                    hoverBackground: Color.red.opacity(0.24),
                    action: onCancel
                )
            }

            ToolbarPrimaryButton(
                state: state,
                hoverKey: "primary_done",
                title: state.isCropping ? t("shot.action.apply_crop") : t("shot.action.done"),
                help: state.isCropping ? t("shot.action.apply_crop") : t("shot.action.copy_done")
            ) {
                if state.isCropping, let onApplyCrop {
                    onApplyCrop()
                } else {
                    onCopyDone()
                }
            }
            .padding(.leading, 4)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(toolbarBackdrop)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(toolbarBorder)
        .shadow(color: .black.opacity(0.38), radius: 14, x: 0, y: 6)
        .shadow(color: .black.opacity(0.20), radius: 2, x: 0, y: 1)
        .fixedSize()
    }

    private var styleBar: some View {
        HStack(spacing: 7) {
            if state.tool.supportsLineWidth {
                HStack(spacing: 2) {
                    ForEach(AnnotationLineWidth.allCases) { width in
                        let selected = state.lineWidth == width
                        let lwTip: String = {
                            switch width {
                            case .thin: return t("shot.style.thin")
                            case .medium: return t("shot.style.medium")
                            case .thick: return t("shot.style.thick")
                            }
                        }()
                        ToolbarSelectableTile(
                            state: state,
                            hoverKey: "lw_\(width.rawValue)",
                            size: CGSize(width: 24, height: 24),
                            cornerRadius: 6,
                            isSelected: selected,
                            help: lwTip
                        ) {
                            state.applyLineWidthToSelectionIfNeeded(width)
                        } content: {
                            Circle()
                                .fill(selected ? Color.white : Color.white.opacity(0.62))
                                .frame(width: width.dotSize, height: width.dotSize)
                        }
                    }
                }
            }

            if state.tool.supportsFillToggle {
                smallDivider
                ToolbarSelectableTile(
                    state: state,
                    hoverKey: "fill_toggle",
                    size: CGSize(width: 26, height: 24),
                    cornerRadius: 6,
                    isSelected: state.isFilled,
                    help: t("shot.style.fill")
                ) {
                    state.applyFillToSelectionIfNeeded(!state.isFilled)
                } content: {
                    Image(systemName: state.isFilled ? "square.fill" : "square")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(state.isFilled ? Color.white : Color.white.opacity(0.86))
                }
            }

            if state.tool == .arrow {
                smallDivider
                HStack(spacing: 2) {
                    ForEach(ArrowStyle.allCases) { style in
                        let active = state.arrowStyle == style
                        ToolbarSelectableTile(
                            state: state,
                            hoverKey: "arrow_\(style.rawValue)",
                            size: CGSize(width: 26, height: 24),
                            cornerRadius: 6,
                            isSelected: active,
                            help: t("shot.arrow.\(style.rawValue)")
                        ) {
                            state.applyArrowStyleToSelectionIfNeeded(style)
                        } content: {
                            Image(systemName: style.symbolName)
                                .font(.system(size: 11.5, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? .white : .white.opacity(0.8))
                        }
                    }
                }
            }

            if state.tool == .mosaic {
                HStack(spacing: 3) {
                    ForEach(MosaicStyle.allCases) { style in
                        let active = state.mosaicStyle == style
                        let mKey = "mosaic_\(style.rawValue)"
                        let mLabel = t("shot.style.\(style.rawValue)")
                        Button {
                            state.applyMosaicStyleToSelectionIfNeeded(style)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: style.symbolName)
                                    .font(.system(size: 10.5, weight: .medium))
                                Text(mLabel)
                                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(active ? .white : .white.opacity(0.78))
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(active ? Color.accentColor : (state.hoveredToolbarKey == mKey ? Color.white.opacity(0.14) : Color.white.opacity(0.08)))
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .reportToolbarMidX(key: mKey)
                        .onHover { hovering in
                            if hovering {
                                state.setHovered(mKey, tooltip: mLabel)
                            } else {
                                state.clearHovered(mKey)
                            }
                        }
                    }
                }
            }

            if state.tool == .text {
                HStack(spacing: 3) {
                    ToolbarSelectableTile(state: state, hoverKey: "font_minus", size: CGSize(width: 26, height: 24), cornerRadius: 6, isSelected: false, help: t("shot.text.smaller")) {
                        state.fontSize = max(12, state.fontSize - 2)
                    } content: {
                        Text("A-").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.88))
                    }
                    Text("\(Int(state.fontSize))")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(minWidth: 22)
                    ToolbarSelectableTile(state: state, hoverKey: "font_plus", size: CGSize(width: 26, height: 24), cornerRadius: 6, isSelected: false, help: t("shot.text.larger")) {
                        state.fontSize = min(48, state.fontSize + 2)
                    } content: {
                        Text("A+").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.88))
                    }
                    smallDivider
                    ForEach(TextStyle.allCases) { ts in
                        let active = state.textStyle == ts
                        ToolbarSelectableTile(state: state, hoverKey: "ts_\(ts.rawValue)", size: CGSize(width: 24, height: 24), cornerRadius: 6, isSelected: active, help: t("shot.text.\(ts.rawValue)")) {
                            state.applyTextStyleToSelectionIfNeeded(ts)
                        } content: {
                            Image(systemName: ts.symbolName)
                                .font(.system(size: 10.5, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? .white : .white.opacity(0.82))
                        }
                    }
                }
            }

            if state.tool == .emoji {
                HStack(spacing: 2) {
                    ForEach(AnnotationSessionState.emojiPalette, id: \.self) { em in
                        let active = state.selectedEmoji == em
                        ToolbarSelectableTile(state: state, hoverKey: "em_\(em)", size: CGSize(width: 26, height: 24), cornerRadius: 6, isSelected: active, help: nil) {
                            state.selectedEmoji = em
                        } content: {
                            Text(em).font(.system(size: 14))
                        }
                    }
                }
            }

            if state.tool == .step {
                HStack(spacing: 4) {
                    Text(t("shot.step.next_label"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.68))
                    ToolbarSelectableTile(state: state, hoverKey: "step_minus", size: CGSize(width: 22, height: 22), cornerRadius: 6, isSelected: false, help: t("shot.step.dec")) {
                        state.nextStepNumber = max(1, state.nextStepNumber - 1)
                    } content: {
                        Image(systemName: "minus").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.86))
                    }
                    Text("\(state.nextStepNumber)")
                        .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(minWidth: 18)
                    ToolbarSelectableTile(state: state, hoverKey: "step_plus", size: CGSize(width: 22, height: 22), cornerRadius: 6, isSelected: false, help: t("shot.step.inc")) {
                        state.nextStepNumber = min(99, state.nextStepNumber + 1)
                    } content: {
                        Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.86))
                    }
                    smallDivider
                    ToolbarSelectableTile(state: state, hoverKey: "step_renumber", size: CGSize(width: 66, height: 22), cornerRadius: 6, isSelected: false, help: t("shot.step.renumber")) {
                        state.renumberStepsContinuously()
                    } content: {
                        HStack(spacing: 3) {
                            Image(systemName: "list.number").font(.system(size: 10.5, weight: .medium))
                            Text(t("shot.step.renumber")).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                        }
                        .foregroundStyle(.white.opacity(0.88))
                    }
                    ToolbarSelectableTile(state: state, hoverKey: "step_reset1", size: CGSize(width: 56, height: 22), cornerRadius: 6, isSelected: false, help: t("shot.step.reset")) {
                        state.resetNextStepToOne()
                    } content: {
                        Text(t("shot.step.reset")).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.82)).lineLimit(1)
                    }
                }
            }

            if state.tool.supportsStrokeColor {
                if state.tool.supportsLineWidth || state.tool == .text || state.tool == .step {
                    smallDivider
                }
                HStack(spacing: 1) {
                    ForEach(Array(AnnotationColor.palette.enumerated()), id: \.offset) { idx, swatch in
                        ToolbarColorSwatchButton(state: state, hoverKey: "color_\(idx)", swatch: swatch, isSelected: state.color == swatch) {
                            state.applyColorToSelectionIfNeeded(swatch)
                        }
                    }
                }
            }

            if showEditorTransformButtons, let onSavePreset {
                smallDivider
                HStack(spacing: 3) {
                    ForEach(state.presets.prefix(3)) { preset in
                        let pKey = "preset_\(preset.id.uuidString)"
                        Button {
                            state.applyPreset(preset)
                        } label: {
                            Circle()
                                .fill(Color(red: preset.color.red, green: preset.color.green, blue: preset.color.blue))
                                .frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.7), lineWidth: 1))
                                .padding(3)
                        }
                        .buttonStyle(.plain)
                        .reportToolbarMidX(key: pKey)
                        .onHover { hovering in
                            if hovering {
                                state.setHovered(pKey, tooltip: preset.name)
                            } else {
                                state.clearHovered(pKey)
                            }
                        }
                        .help(preset.name)
                        .contextMenu {
                            Button(t("action.delete"), role: .destructive) {
                                onDeletePreset?(preset.id)
                            }
                        }
                    }
                    ToolbarSelectableTile(state: state, hoverKey: "preset_save", size: CGSize(width: 22, height: 22), cornerRadius: 5, isSelected: false, help: t("shot.preset.save")) {
                        let name = "\(t("shot.tool.\(state.tool.rawValue)")) #\(state.presets.count + 1)"
                        onSavePreset(state.makeCurrentPreset(name: name))
                    } content: {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(toolbarBackdrop)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(toolbarBorderSecondary)
        .shadow(color: .black.opacity(0.32), radius: 10, x: 0, y: 4)
        .fixedSize()
    }

    private var backgroundBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                ForEach(BackgroundPreset.allCases) { preset in
                    let active = state.backgroundSettings.preset == preset
                    let bgKey = "bg_\(preset.rawValue)"
                    Button {
                        state.backgroundSettings.preset = preset
                    } label: {
                        backgroundSwatch(preset)
                            .frame(width: 22, height: 22)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(active ? Color.white : Color.white.opacity(0.24), lineWidth: active ? 2 : 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .reportToolbarMidX(key: bgKey)
                    .onHover { hovering in
                        if hovering {
                            state.setHovered(bgKey, tooltip: preset.rawValue.capitalized)
                        } else {
                            state.clearHovered(bgKey)
                        }
                    }
                    .help(preset.rawValue)
                }
            }

            smallDivider

            HStack(spacing: 6) {
                Text(t("shot.bg.padding"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.75))
                Slider(value: $state.backgroundSettings.padding, in: 0...120)
                    .frame(width: 64)
                    .controlSize(.mini)

                Text(t("shot.bg.radius"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.75))
                Slider(value: $state.backgroundSettings.cornerRadius, in: 0...32)
                    .frame(width: 56)
                    .controlSize(.mini)

                Text(t("shot.bg.shadow"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.75))
                Slider(value: $state.backgroundSettings.shadowRadius, in: 0...56)
                    .frame(width: 56)
                    .controlSize(.mini)
            }

            smallDivider

            HStack(spacing: 2) {
                ForEach(BackgroundAspectRatio.allCases) { ratio in
                    let active = state.backgroundSettings.aspectRatio == ratio
                    Button {
                        state.backgroundSettings.aspectRatio = ratio
                    } label: {
                        Text(ratio.label)
                            .font(.system(size: 10, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? .white : .white.opacity(0.72))
                            .padding(.horizontal, 6)
                            .frame(height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(active ? Color.accentColor : Color.white.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(toolbarBackdrop)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(toolbarBorderSecondary)
        .shadow(color: .black.opacity(0.32), radius: 10, x: 0, y: 4)
        .fixedSize()
    }

    @ViewBuilder
    private func backgroundSwatch(_ preset: BackgroundPreset) -> some View {
        switch preset {
        case .none:
            ZStack {
                Color.white.opacity(0.12)
                Image(systemName: "nosign")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
        case .transparent:
            ZStack {
                Color.white.opacity(0.9)
                Path { path in
                    for row in 0..<4 {
                        for col in 0..<4 where (row + col) % 2 == 0 {
                            path.addRect(CGRect(x: CGFloat(col) * 5.5, y: CGFloat(row) * 5.5, width: 5.5, height: 5.5))
                        }
                    }
                }
                .fill(Color.gray.opacity(0.45))
            }
        case .solid:
            Color(red: state.backgroundSettings.customSolidColor.red, green: state.backgroundSettings.customSolidColor.green, blue: state.backgroundSettings.customSolidColor.blue)
        default:
            if let g = preset.gradientColors {
                LinearGradient(
                    colors: [
                        Color(red: g.start.red, green: g.start.green, blue: g.start.blue),
                        Color(red: g.end.red, green: g.end.green, blue: g.end.blue)
                    ],
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )
            } else {
                Color.gray
            }
        }
    }

    private func toolButton(_ tool: AnnotationTool) -> some View {
        let active = state.tool == tool
        return ToolbarHoverIconButton(
            state: state,
            hoverKey: "tool_\(tool.rawValue)",
            symbol: tool.symbolName,
            pointSize: 13.0,
            isSelected: active,
            disabled: false,
            tint: Color.white.opacity(0.86),
            hoverTint: Color.white,
            hoverBackground: Color.white.opacity(0.14),
            help: "\(t("shot.tool.\(tool.rawValue)")) (\(tool.shortcutHint))"
        ) {
            state.tool = tool
            state.showBackgroundPanel = false
            state.isCropping = false
            if tool != .select {
                state.selectedID = nil
            }
            onToolSelected?(tool)
        }
    }

    private func actionIconButton(
        symbol: String,
        help: String,
        tint: Color = Color.white.opacity(0.88),
        hoverTint: Color = Color.white,
        hoverBackground: Color = Color.white.opacity(0.14),
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        ToolbarHoverIconButton(
            state: state,
            hoverKey: "act_\(symbol)",
            symbol: symbol,
            pointSize: 12.5,
            isSelected: false,
            disabled: disabled,
            tint: tint,
            hoverTint: hoverTint,
            hoverBackground: hoverBackground,
            help: help,
            action: action
        )
    }

    private var barDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 4)
    }

    private var smallDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 15)
    }

    private var toolbarBackdrop: some View {
        ZStack {
            ToolbarVisualEffectView(material: .hudWindow, blendingMode: .withinWindow)
            Color(red: 0.09, green: 0.10, blue: 0.12).opacity(0.54)
            LinearGradient(
                colors: [Color.white.opacity(0.11), Color.white.opacity(0.02), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var toolbarBorder: some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.28), Color.white.opacity(0.11)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.75
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.45), lineWidth: 0.5)
                    .padding(-0.5)
            )
    }

    private var toolbarBorderSecondary: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.24), Color.white.opacity(0.10)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.75
            )
    }
}

// MARK: - Crisp Native Glass & Full-Hit-Box Hover Controls (no @State macros for CLT compatibility)

private struct ToolbarItemMidXPreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private extension View {
    func reportToolbarMidX(key: String) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ToolbarItemMidXPreferenceKey.self,
                    value: [key: proxy.frame(in: .named("annotationToolbarRoot")).midX]
                )
            }
        )
    }
}

private struct ToolbarVisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

private struct ToolbarHoverIconButton: View {
    @ObservedObject var state: AnnotationSessionState
    let hoverKey: String
    let symbol: String
    let pointSize: CGFloat
    let isSelected: Bool
    let disabled: Bool
    let tint: Color
    let hoverTint: Color
    let hoverBackground: Color
    let help: String
    let action: () -> Void

    var body: some View {
        let isHovered = (state.hoveredToolbarKey == hoverKey)
        let bg: Color = {
            if disabled { return .clear }
            if isSelected { return Color.accentColor }
            return isHovered ? hoverBackground : .clear
        }()
        let fg: Color = {
            if disabled { return Color.white.opacity(0.26) }
            if isSelected { return .white }
            return isHovered ? hoverTint : tint
        }()

        Button(action: action) {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: pointSize, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(fg)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(bg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isSelected ? Color.white.opacity(0.22) : Color.clear, lineWidth: 0.75)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .reportToolbarMidX(key: hoverKey)
        .onHover { hovering in
            if hovering {
                state.setHovered(hoverKey, tooltip: help)
            } else {
                state.clearHovered(hoverKey)
            }
        }
        .help(help)
    }
}

private struct ToolbarSelectableTile<Content: View>: View {
    @ObservedObject var state: AnnotationSessionState
    let hoverKey: String
    let size: CGSize
    let cornerRadius: CGFloat
    let isSelected: Bool
    let help: String?
    let action: () -> Void
    let content: Content

    init(
        state: AnnotationSessionState,
        hoverKey: String,
        size: CGSize,
        cornerRadius: CGFloat,
        isSelected: Bool,
        help: String?,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.state = state
        self.hoverKey = hoverKey
        self.size = size
        self.cornerRadius = cornerRadius
        self.isSelected = isSelected
        self.help = help
        self.action = action
        self.content = content()
    }

    var body: some View {
        let isHovered = (state.hoveredToolbarKey == hoverKey)
        let base = Button(action: action) {
            content
                .frame(width: size.width, height: size.height)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            isSelected
                                ? Color.white.opacity(0.24)
                                : (isHovered ? Color.white.opacity(0.12) : Color.clear)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .reportToolbarMidX(key: hoverKey)
        .onHover { hovering in
            if hovering {
                state.setHovered(hoverKey, tooltip: help)
            } else {
                state.clearHovered(hoverKey)
            }
        }

        if let help {
            base.help(help)
        } else {
            base
        }
    }
}

private struct ToolbarColorSwatchButton: View {
    @ObservedObject var state: AnnotationSessionState
    let hoverKey: String
    let swatch: AnnotationColor
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let isHovered = (state.hoveredToolbarKey == hoverKey)
        let color = Color(red: swatch.red, green: swatch.green, blue: swatch.blue)
        Button(action: action) {
            ZStack {
                if isSelected {
                    Circle()
                        .strokeBorder(Color.white, lineWidth: 1.75)
                        .frame(width: 20, height: 20)
                } else if isHovered {
                    Circle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 21, height: 21)
                }

                Circle()
                    .fill(color)
                    .frame(width: 13.5, height: 13.5)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75)
                    )
            }
            .frame(width: 22, height: 22)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                state.setHovered(hoverKey, tooltip: nil)
            } else {
                state.clearHovered(hoverKey)
            }
        }
    }
}

private struct ToolbarPrimaryButton: View {
    @ObservedObject var state: AnnotationSessionState
    let hoverKey: String
    let title: String
    let help: String
    let action: () -> Void

    var body: some View {
        let isHovered = (state.hoveredToolbarKey == hoverKey)
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11.5, weight: .bold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: isHovered
                                ? [Color.accentColor.opacity(0.95), Color.accentColor]
                                : [Color.accentColor, Color.accentColor.opacity(0.86)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .reportToolbarMidX(key: hoverKey)
        .onHover { hovering in
            if hovering {
                state.setHovered(hoverKey, tooltip: help)
            } else {
                state.clearHovered(hoverKey)
            }
        }
        .help(help)
    }
}
