import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import TinyClipboardCore
import UniformTypeIdentifiers

@MainActor
final class QuickAccessCardViewModel: ObservableObject, Identifiable {
    let id: UUID
    let thumbnail: NSImage
    let dimensionsLabel: String
    let tempDragURL: URL?
    let language: ResolvedLanguage
    @Published var isHovered: Bool = false
    @Published var copiedFlash: Bool = false

    init(
        id: UUID = UUID(),
        image: CGImage,
        pngData: Data,
        language: ResolvedLanguage
    ) {
        self.id = id
        self.dimensionsLabel = "\(image.width) × \(image.height)"
        self.language = language

        let maxDim: CGFloat = 240
        let scale = min(1.0, min(maxDim / max(1, CGFloat(image.width)), maxDim / max(1, CGFloat(image.height))))
        let size = NSSize(
            width: max(1, (CGFloat(image.width) * scale).rounded()),
            height: max(1, (CGFloat(image.height) * scale).rounded())
        )
        self.thumbnail = NSImage(cgImage: image, size: size)

        let dragDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ClipoDrag", isDirectory: true)
        try? FileManager.default.createDirectory(at: dragDir, withIntermediateDirectories: true)
        let url = dragDir.appendingPathComponent("clipo-shot-\(id.uuidString.prefix(8)).png")
        try? pngData.write(to: url, options: .atomic)
        self.tempDragURL = url
    }
}

private struct QuickAccessDragSourceView: NSViewRepresentable {
    let image: NSImage
    let fileURL: URL?
    let onTap: () -> Void

    func makeNSView(context: Context) -> QuickAccessDraggableNSView {
        let view = QuickAccessDraggableNSView()
        view.dragImage = image
        view.fileURL = fileURL
        view.onTap = onTap
        return view
    }

    func updateNSView(_ nsView: QuickAccessDraggableNSView, context: Context) {
        nsView.dragImage = image
        nsView.fileURL = fileURL
        nsView.onTap = onTap
    }
}

private final class QuickAccessDraggableNSView: NSView, NSDraggingSource {
    var dragImage: NSImage?
    var fileURL: URL?
    var onTap: (() -> Void)?
    private var mouseDownPoint: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownPoint = nil }
        guard let start = mouseDownPoint else { return }
        let end = convert(event.locationInWindow, from: nil)
        if hypot(end.x - start.x, end.y - start.y) < 4 {
            onTap?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        let curr = convert(event.locationInWindow, from: nil)
        guard hypot(curr.x - start.x, curr.y - start.y) >= 4 else { return }
        mouseDownPoint = nil

        guard let fileURL else { return }
        let pbItem = NSPasteboardItem()
        pbItem.setString(fileURL.absoluteString, forType: .fileURL)
        if let img = dragImage, let tiff = img.tiffRepresentation {
            pbItem.setData(tiff, forType: .tiff)
        }
        let dragItem = NSDraggingItem(pasteboardWriter: pbItem)
        let previewFrame = bounds.insetBy(dx: 4, dy: 4)
        dragItem.setDraggingFrame(previewFrame, contents: dragImage)
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return [.copy, .generic, .link]
    }
}

private struct QuickAccessCardView: View {
    @ObservedObject var vm: QuickAccessCardViewModel
    let onCopy: () -> Void
    let onEdit: () -> Void
    let onPin: () -> Void
    let onOCR: () -> Void
    let onSave: () -> Void
    let onClose: () -> Void

    var body: some View {
        let lang = vm.language
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: vm.thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 236, height: 132)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        QuickAccessDragSourceView(image: vm.thumbnail, fileURL: vm.tempDragURL, onTap: onEdit)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                    )

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.black.opacity(0.65)))
                }
                .buttonStyle(.plain)
                .padding(6)
                .help(L10n.string("shot.action.cancel", language: lang))

                if vm.copiedFlash {
                    Text(L10n.string("shot.qa.copied", language: lang))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.75)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            HStack(spacing: 3) {
                Text(vm.dimensionsLabel)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                qaIcon("doc.on.doc", help: L10n.string("preview.copy_only", language: lang)) {
                    onCopy()
                    vm.copiedFlash = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                        vm.copiedFlash = false
                    }
                }
                qaIcon("pencil", help: L10n.string("action.annotate", language: lang), action: onEdit)
                qaIcon("pin", help: L10n.string("shot.action.pin", language: lang), action: onPin)
                qaIcon("text.viewfinder", help: L10n.string("action.ocr", language: lang), action: onOCR)
                qaIcon("square.and.arrow.down", help: L10n.string("shot.action.save", language: lang), action: onSave)
            }
            .padding(.horizontal, 2)
        }
        .padding(8)
        .frame(width: 252)
        .background(
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.32), radius: 14, x: 0, y: 6)
        .onHover { hovering in
            vm.isHovered = hovering
        }
    }

    private func qaIcon(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary.opacity(0.88))
                .frame(width: 24, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private final class QuickAccessPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.setFrame(contentRect, display: false)
        self.level = .floating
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

/// Bottom-right Quick Access preview overlay with stacked cards and drag-out sharing.
/// Supports stacked cards, hover-pause auto-dismiss, drag-out PNG sharing, and one-click actions.
@MainActor
public final class QuickAccessOverlayController {
    private struct Entry {
        let id: UUID
        let panel: QuickAccessPanel
        let viewModel: QuickAccessCardViewModel
        let image: CGImage
        let item: ClipboardItem
        var dismissWork: DispatchWorkItem?
    }

    private let settings: AppSettings
    private var entries: [Entry] = []
    private let maxVisible = 3

    public var onCopy: ((ClipboardItem, CGImage) -> Void)?
    public var onEdit: ((ClipboardItem, CGImage) -> Void)?
    public var onPin: ((ClipboardItem) -> Void)?
    public var onOCR: ((CGImage) -> Void)?
    public var onSave: ((CGImage) -> Void)?

    public init(settings: AppSettings) {
        self.settings = settings
    }

    public func present(image: CGImage, item: ClipboardItem, pngData: Data) {
        guard settings.screenshotQuickAccessEnabled else { return }

        while entries.count >= maxVisible {
            if let oldest = entries.first {
                dismiss(id: oldest.id)
            }
        }

        let id = UUID()
        let vm = QuickAccessCardViewModel(id: id, image: image, pngData: pngData, language: settings.resolvedLanguage)
        let cardView = QuickAccessCardView(
            vm: vm,
            onCopy: { [weak self] in
                self?.onCopy?(item, image)
            },
            onEdit: { [weak self] in
                self?.dismiss(id: id)
                self?.onEdit?(item, image)
            },
            onPin: { [weak self] in
                self?.dismiss(id: id)
                self?.onPin?(item)
            },
            onOCR: { [weak self] in
                self?.onOCR?(image)
            },
            onSave: { [weak self] in
                self?.onSave?(image)
            },
            onClose: { [weak self] in
                self?.dismiss(id: id)
            }
        )

        let cardSize = NSSize(width: 252, height: 178)
        let panel = QuickAccessPanel(contentRect: NSRect(origin: .zero, size: cardSize))
        panel.contentView = NSHostingView(rootView: cardView)

        let entry = Entry(id: id, panel: panel, viewModel: vm, image: image, item: item, dismissWork: nil)
        entries.append(entry)
        relayout(animated: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1.0
        }

        scheduleAutoDismissIfNeeded(id: id)
    }

    /// Presents a finished MP4 / GIF export in the Quick Access card stack for instant drag-out sharing.
    public func presentExportedMedia(
        preview: NSImage,
        fileURL: URL,
        badge: String,
        onOpenStudio: @escaping () -> Void
    ) {
        guard settings.screenshotQuickAccessEnabled else { return }

        while entries.count >= maxVisible {
            if let oldest = entries.first {
                dismiss(id: oldest.id)
            }
        }

        let id = UUID()
        guard let tiff = preview.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let cg = bitmap.cgImage else { return }

        let vm = QuickAccessCardViewModel(id: id, image: cg, pngData: Data(), language: settings.resolvedLanguage)
        let dismissCard: () -> Void = { [weak self] in
            self?.dismiss(id: id)
        }
        let cardView = VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: preview)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 236, height: 132)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        QuickAccessDragSourceView(image: preview, fileURL: fileURL, onTap: onOpenStudio)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                    )

                Button(action: dismissCard) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.black.opacity(0.65)))
                }
                .buttonStyle(.plain)
                .padding(6)
            }

            HStack(spacing: 4) {
                Text(badge)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.red.opacity(0.82)))
                Text(fileURL.lastPathComponent)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Button(action: onOpenStudio) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 24, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help(L10n.string("rec.studio.title", language: settings.resolvedLanguage))
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 24, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help(L10n.string("rec.studio.reveal", language: settings.resolvedLanguage))
            }
            .padding(.horizontal, 2)
        }
        .padding(8)
        .frame(width: 252)
        .background(VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.32), radius: 14, x: 0, y: 6)

        let dummyItem = ClipboardItem(contentHash: fileURL.path, type: .file, textContent: fileURL.lastPathComponent, fileURLs: [fileURL.path], sourceApp: "Clipo")
        let panel = QuickAccessPanel(contentRect: NSRect(origin: .zero, size: NSSize(width: 252, height: 178)))
        panel.contentView = NSHostingView(rootView: cardView)
        entries.append(Entry(id: id, panel: panel, viewModel: vm, image: cg, item: dummyItem, dismissWork: nil))
        relayout(animated: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1.0
        }
        scheduleAutoDismissIfNeeded(id: id)
    }

    public func dismiss(id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        let removed = entries.remove(at: idx)
        removed.dismissWork?.cancel()
        removed.panel.orderOut(nil)
        removed.panel.close()
        relayout(animated: true)
    }

    public func dismissAll() {
        for entry in entries {
            entry.dismissWork?.cancel()
            entry.panel.orderOut(nil)
            entry.panel.close()
        }
        entries.removeAll()
    }

    private func scheduleAutoDismissIfNeeded(id: UUID) {
        let secs = settings.screenshotQuickAccessAutoDismissSeconds
        guard secs > 0 else { return }
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].dismissWork?.cancel()

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, let currentIdx = self.entries.firstIndex(where: { $0.id == id }) else { return }
                if self.entries[currentIdx].viewModel.isHovered {
                    self.scheduleAutoDismissIfNeeded(id: id)
                    return
                }
                self.dismiss(id: id)
            }
        }
        entries[idx].dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(secs), execute: work)
    }

    private func relayout(animated: Bool) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let marginX: CGFloat = 18
        let marginY: CGFloat = 18
        let spacing: CGFloat = 12

        for (index, entry) in entries.reversed().enumerated() {
            let size = entry.panel.frame.size
            let target = NSPoint(
                x: vf.maxX - size.width - marginX,
                y: vf.minY + marginY + CGFloat(index) * (size.height + spacing)
            )
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.16
                    entry.panel.animator().setFrameOrigin(target)
                }
            } else {
                entry.panel.setFrameOrigin(target)
            }
        }
    }
}
