import AppKit
import Foundation
import TinyClipboardCore

#if canImport(_Translation_SwiftUI)
import SwiftUI
import _Translation_SwiftUI
#endif

/// Optional system offline translation bridge powered by Apple's Translation framework (macOS 15+).
/// Zero bundle size impact; gracefully informs users on macOS 13–14.
@MainActor
public enum SystemTranslationService {
    public static var isAvailable: Bool {
        if #available(macOS 15.0, *) {
            return true
        }
        return false
    }

    public static func presentTranslation(for text: String, language: ResolvedLanguage) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        #if canImport(_Translation_SwiftUI)
        if #available(macOS 15.0, *) {
            TranslationSheetPresenter.shared.present(text: trimmed, language: language)
            return
        }
        #endif

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.string("action.translate", language: language)
        alert.informativeText = L10n.string("action.translate_unavailable", language: language)
        alert.runModal()
    }
}

#if canImport(_Translation_SwiftUI)
@available(macOS 15.0, *)
@MainActor
private final class TranslationSheetPresenter: NSObject, NSWindowDelegate {
    static let shared = TranslationSheetPresenter()
    private var window: NSWindow?

    func present(text: String, language: ResolvedLanguage) {
        if let existing = window {
            existing.orderOut(nil)
            existing.close()
            self.window = nil
        }

        let vm = TranslationViewModel(text: text)
        let view = TranslationHostView(viewModel: vm)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 260),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.string("action.translate", language: language)
        win.isReleasedWhenClosed = false
        win.level = .floating
        win.contentView = NSHostingView(rootView: view)
        win.delegate = self
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

@available(macOS 15.0, *)
@MainActor
private final class TranslationViewModel: ObservableObject {
    @Published var sourceText: String
    @Published var isPresented: Bool = true

    init(text: String) {
        self.sourceText = text
    }
}

@available(macOS 15.0, *)
private struct TranslationHostView: View {
    @ObservedObject var viewModel: TranslationViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $viewModel.sourceText)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(12)
        .frame(minWidth: 380, minHeight: 200)
        .translationPresentation(isPresented: $viewModel.isPresented, text: viewModel.sourceText)
    }
}
#endif
