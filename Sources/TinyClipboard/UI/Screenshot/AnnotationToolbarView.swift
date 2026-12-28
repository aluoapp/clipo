import AppKit
import SwiftUI
import TinyClipboardCore

@MainActor
public final class AnnotationSessionState: ObservableObject {
    @Published public var tool: AnnotationTool = .arrow
    @Published public var color: AnnotationColor = .red
    @Published public var lineWidth: AnnotationLineWidth = .medium
    @Published public var isFilled: Bool = false
    @Published public var mosaicStyle: MosaicStyle = .pixelate
    @Published public var fontSize: CGFloat = 20

    @Published public private(set) var annotations: [AnnotationItem] = []
    @Published public var selectedID: UUID?
    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false
    @Published public var nextStepNumber: Int = 1
    @Published public var hoveredToolbarKey: String? = nil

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

    /// Re-sequences all remaining `.step` annotations to 1, 2, 3... based on their current numeric order.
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

    private func syncUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }
}

public struct AnnotationToolbarView: View {
    @ObservedObject var state: AnnotationSessionState
    let language: ResolvedLanguage
    let showScrollCaptureButton: Bool
    let onToolSelected: ((AnnotationTool) -> Void)?
    let onStartScrollCapture: (() -> Void)?
    let onOCR: (() -> Void)?
    let onQR: (() -> Void)?
    let onPin: () -> Void
    let onSave: () -> Void
    let onCancel: () -> Void
    let onCopyDone: () -> Void

    public init(
        state: AnnotationSessionState,
        language: ResolvedLanguage,
        showScrollCaptureButton: Bool,
        onToolSelected: ((AnnotationTool) -> Void)? = nil,
        onStartScrollCapture: (() -> Void)? = nil,
        onOCR: (() -> Void)? = nil,
        onQR: (() -> Void)? = nil,
        onPin: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onCopyDone: @escaping () -> Void
    ) {
        self.state = state
        self.language = language
        self.showScrollCaptureButton = showScrollCaptureButton
        self.onToolSelected = onToolSelected
        self.onStartScrollCapture = onStartScrollCapture
        self.onOCR = onOCR
        self.onQR = onQR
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
            if shouldShowStyleBar {
                styleBar
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.12), value: shouldShowStyleBar)
        .animation(.easeOut(duration: 0.12), value: state.tool)
    }

    private var shouldShowStyleBar: Bool {
        state.tool != .select
    }

    private var mainBar: some View {
        HStack(spacing: 2) {
            HStack(spacing: 2) {
                ForEach(AnnotationTool.allCases) { tool in
                    toolButton(tool)
                }
            }

            barDivider

            HStack(spacing: 2) {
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

            barDivider

            HStack(spacing: 2) {
                if showScrollCaptureButton, let onStartScrollCapture {
                    actionIconButton(
                        symbol: "arrow.up.and.down.text.horizontal",
                        help: t("shot.action.scroll_capture")
                    ) {
                        onStartScrollCapture()
                    }
                }

                if let onOCR {
                    actionIconButton(
                        symbol: "text.viewfinder",
                        help: t("action.ocr")
                    ) {
                        onOCR()
                    }
                }

                if let onQR {
                    actionIconButton(
                        symbol: "qrcode.viewfinder",
                        help: t("action.qr")
                    ) {
                        onQR()
                    }
                }

                actionIconButton(
                    symbol: "pin",
                    help: t("shot.action.pin")
                ) {
                    onPin()
                }

                actionIconButton(
                    symbol: "square.and.arrow.down",
                    help: t("shot.action.save")
                ) {
                    onSave()
                }

                actionIconButton(
                    symbol: "xmark",
                    help: t("shot.action.cancel"),
                    tint: Color.white.opacity(0.84),
                    hoverTint: Color(red: 1.0, green: 0.42, blue: 0.42),
                    hoverBackground: Color.red.opacity(0.24)
                ) {
                    onCancel()
                }
            }

            ToolbarPrimaryButton(
                state: state,
                hoverKey: "primary_done",
                title: t("shot.action.done"),
                help: t("shot.action.copy_done"),
                action: onCopyDone
            )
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
        HStack(spacing: 8) {
            if state.tool.supportsLineWidth {
                HStack(spacing: 2) {
                    ForEach(AnnotationLineWidth.allCases) { width in
                        let selected = state.lineWidth == width
                        ToolbarSelectableTile(
                            state: state,
                            hoverKey: "lw_\(width.rawValue)",
                            size: CGSize(width: 26, height: 26),
                            cornerRadius: 7,
                            isSelected: selected,
                            help: nil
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
                    size: CGSize(width: 28, height: 26),
                    cornerRadius: 7,
                    isSelected: state.isFilled,
                    help: t("shot.style.fill")
                ) {
                    state.applyFillToSelectionIfNeeded(!state.isFilled)
                } content: {
                    Image(systemName: state.isFilled ? "square.fill" : "square")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(state.isFilled ? Color.white : Color.white.opacity(0.86))
                }
            }

            if state.tool == .mosaic {
                HStack(spacing: 4) {
                    ForEach(MosaicStyle.allCases) { style in
                        let active = state.mosaicStyle == style
                        Button {
                            state.applyMosaicStyleToSelectionIfNeeded(style)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: style.symbolName)
                                    .font(.system(size: 11, weight: .medium))
                                Text(t(style == .pixelate ? "shot.style.pixelate" : "shot.style.blur"))
                                    .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                            }
                            .foregroundStyle(active ? .white : .white.opacity(0.78))
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(active ? Color.accentColor : Color.white.opacity(0.08))
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if state.tool == .text {
                HStack(spacing: 4) {
                    ToolbarSelectableTile(
                        state: state,
                        hoverKey: "font_minus",
                        size: CGSize(width: 28, height: 24),
                        cornerRadius: 6,
                        isSelected: false,
                        help: nil
                    ) {
                        state.fontSize = max(12, state.fontSize - 2)
                    } content: {
                        Text("A-")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                    }

                    Text("\(Int(state.fontSize))")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(minWidth: 24)

                    ToolbarSelectableTile(
                        state: state,
                        hoverKey: "font_plus",
                        size: CGSize(width: 28, height: 24),
                        cornerRadius: 6,
                        isSelected: false,
                        help: nil
                    ) {
                        state.fontSize = min(48, state.fontSize + 2)
                    } content: {
                        Text("A+")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                }
            }

            if state.tool == .step {
                HStack(spacing: 4) {
                    Text(t("shot.step.next_label"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.68))

                    ToolbarSelectableTile(
                        state: state,
                        hoverKey: "step_minus",
                        size: CGSize(width: 22, height: 22),
                        cornerRadius: 6,
                        isSelected: false,
                        help: nil
                    ) {
                        state.nextStepNumber = max(1, state.nextStepNumber - 1)
                    } content: {
                        Image(systemName: "minus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.86))
                    }

                    Text("\(state.nextStepNumber)")
                        .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(minWidth: 18)

                    ToolbarSelectableTile(
                        state: state,
                        hoverKey: "step_plus",
                        size: CGSize(width: 22, height: 22),
                        cornerRadius: 6,
                        isSelected: false,
                        help: nil
                    ) {
                        state.nextStepNumber = min(99, state.nextStepNumber + 1)
                    } content: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.86))
                    }

                    smallDivider

                    ToolbarSelectableTile(
                        state: state,
                        hoverKey: "step_renumber",
                        size: CGSize(width: 66, height: 22),
                        cornerRadius: 6,
                        isSelected: false,
                        help: t("shot.step.renumber")
                    ) {
                        state.renumberStepsContinuously()
                    } content: {
                        HStack(spacing: 3) {
                            Image(systemName: "list.number")
                                .font(.system(size: 10.5, weight: .medium))
                            Text(t("shot.step.renumber"))
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white.opacity(0.88))
                    }

                    ToolbarSelectableTile(
                        state: state,
                        hoverKey: "step_reset1",
                        size: CGSize(width: 58, height: 22),
                        cornerRadius: 6,
                        isSelected: false,
                        help: t("shot.step.reset")
                    ) {
                        state.resetNextStepToOne()
                    } content: {
                        Text(t("shot.step.reset"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                    }
                }
            }

            if state.tool.supportsStrokeColor {
                if state.tool.supportsLineWidth || state.tool == .text || state.tool == .step {
                    smallDivider
                }
                HStack(spacing: 2) {
                    ForEach(Array(AnnotationColor.palette.enumerated()), id: \.offset) { idx, swatch in
                        let selected = state.color == swatch
                        ToolbarColorSwatchButton(
                            state: state,
                            hoverKey: "color_\(idx)",
                            swatch: swatch,
                            isSelected: selected
                        ) {
                            state.applyColorToSelectionIfNeeded(swatch)
                        }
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

    private func toolButton(_ tool: AnnotationTool) -> some View {
        let active = state.tool == tool
        return ToolbarHoverIconButton(
            state: state,
            hoverKey: "tool_\(tool.rawValue)",
            symbol: tool.symbolName,
            pointSize: 13.5,
            isSelected: active,
            disabled: false,
            tint: Color.white.opacity(0.86),
            hoverTint: Color.white,
            hoverBackground: Color.white.opacity(0.14),
            help: "\(t("shot.tool.\(tool.rawValue)")) (\(tool.shortcutHint))"
        ) {
            state.tool = tool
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
            pointSize: 13.0,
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
                .frame(width: 31, height: 29)
                .background(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(bg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .strokeBorder(isSelected ? Color.white.opacity(0.22) : Color.clear, lineWidth: 0.75)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering in
            if hovering {
                state.hoveredToolbarKey = hoverKey
            } else if state.hoveredToolbarKey == hoverKey {
                state.hoveredToolbarKey = nil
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
        .onHover { hovering in
            if hovering {
                state.hoveredToolbarKey = hoverKey
            } else if state.hoveredToolbarKey == hoverKey {
                state.hoveredToolbarKey = nil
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
                        .frame(width: 21, height: 21)
                } else if isHovered {
                    Circle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 22, height: 22)
                }

                Circle()
                    .fill(color)
                    .frame(width: 14, height: 14)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75)
                    )
            }
            .frame(width: 24, height: 24)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                state.hoveredToolbarKey = hoverKey
            } else if state.hoveredToolbarKey == hoverKey {
                state.hoveredToolbarKey = nil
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
            .frame(height: 29)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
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
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                state.hoveredToolbarKey = hoverKey
            } else if state.hoveredToolbarKey == hoverKey {
                state.hoveredToolbarKey = nil
            }
        }
        .help(help)
    }
}
