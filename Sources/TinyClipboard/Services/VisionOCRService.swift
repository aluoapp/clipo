import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import TinyClipboardCore
import Vision

public enum VisionOCRService {
    /// Performs accurate offline OCR on a CGImage using Apple's built-in Vision framework (zero bundle size overhead).
    public static func recognizeText(in image: CGImage) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                if #available(macOS 13.0, *) {
                    request.automaticallyDetectsLanguage = true
                }
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]

                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                    continuation.resume(returning: lines.joined(separator: "\n"))
                } catch {
                    DiagnosticLog.shared.record("OCR", "Failed: \(error.localizedDescription)")
                    continuation.resume(returning: "")
                }
            }
        }
    }

    /// Detects QR codes and common barcodes offline using Vision.
    public static func detectQRCodes(in image: CGImage) async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNDetectBarcodesRequest()
                request.symbologies = [.qr, .aztec, .dataMatrix, .pdf417, .ean13, .code128]
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([request])
                    let payloads = (request.results ?? []).compactMap { $0.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    var seen = Set<String>()
                    let unique = payloads.filter { seen.insert($0).inserted }
                    continuation.resume(returning: unique)
                } catch {
                    DiagnosticLog.shared.record("QR", "Failed: \(error.localizedDescription)")
                    continuation.resume(returning: [])
                }
            }
        }
    }

    public static func loadCGImage(from url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

@MainActor
final class OCRResultViewModel: ObservableObject {
    @Published var text: String
    @Published var language: ResolvedLanguage
    @Published var copiedFlash: Bool = false

    init(text: String, language: ResolvedLanguage) {
        self.text = text
        self.language = language
    }
}

struct OCRResultWindowView: View {
    @ObservedObject var viewModel: OCRResultViewModel
    let onCopyAll: (String) -> Void
    let onSaveToHistory: (String) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text(L10n.string("ocr.window.title", language: viewModel.language))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(L10n.format("ocr.char_count", language: viewModel.language, viewModel.text.count))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            TextEditor(text: $viewModel.text)
                .font(.system(size: 13))
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack(spacing: 8) {
                Button(L10n.string("shot.action.cancel", language: viewModel.language)) {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(L10n.string("ocr.save_to_history", language: viewModel.language)) {
                    onSaveToHistory(viewModel.text)
                }

                Button(L10n.string("ocr.copy_all", language: viewModel.language)) {
                    onCopyAll(viewModel.text)
                    viewModel.copiedFlash = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                        viewModel.copiedFlash = false
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 420, minHeight: 280)
    }
}

/// Reusable floating result window displaying editable OCR/QR output.
@MainActor
public final class OCRResultWindowController: NSObject, NSWindowDelegate {
    public static let shared = OCRResultWindowController()

    private var window: NSWindow?
    private var viewModel: OCRResultViewModel?

    public func present(
        text: String,
        language: ResolvedLanguage,
        onCopy: @escaping (String) -> Void,
        onSaveToHistory: @escaping (String) -> Void
    ) {
        if let existing = window {
            existing.orderOut(nil)
            existing.close()
            self.window = nil
        }

        let vm = OCRResultViewModel(text: text, language: language)
        self.viewModel = vm

        let view = OCRResultWindowView(
            viewModel: vm,
            onCopyAll: onCopy,
            onSaveToHistory: onSaveToHistory,
            onClose: { [weak self] in
                self?.close()
            }
        )

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 340),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.string("ocr.window.title", language: language)
        win.isReleasedWhenClosed = false
        win.level = .floating
        win.contentView = NSHostingView(rootView: view)
        win.delegate = self
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }

    public func close() {
        window?.orderOut(nil)
        window?.close()
        window = nil
        viewModel = nil
    }

    public func windowWillClose(_ notification: Notification) {
        window = nil
        viewModel = nil
    }
}
