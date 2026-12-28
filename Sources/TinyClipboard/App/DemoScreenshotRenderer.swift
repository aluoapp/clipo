#if DEBUG
import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import TinyClipboardCore

@MainActor
enum DemoScreenshotRenderer {
    static func run(outputDirectory: String) {
        let outDir = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipoDemoShots-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let suiteName = "com.clipo.demo.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let settings = AppSettings(defaults: defaults)
            settings.language = .en
            settings.pasteActionMode = .pasteDirectly
            settings.screenshotQuickAccessEnabled = true
            settings.screenshotFilenameTemplate = "Clipo_{app}_{date}_{time}"

            let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("demo.sqlite"))
            let imgStore = try ImageStore(baseDirectory: tempDir)
            let pasteService = PasteService(imageStore: imgStore, settings: settings)

            let now = Date()
            let demoPNG = makeDemoMockupPNG(width: 960, height: 600)
            let imgID = UUID()
            let storedImg = try imgStore.saveImage(pngData: demoPNG, id: imgID)

            let items: [ClipboardItem] = [
                ClipboardItem(
                    contentHash: ContentHasher.sha256(string: "https://github.com/aluoapp/tiny-clipboard?utm_source=demo", prefix: "text"),
                    type: .link,
                    textContent: "https://github.com/aluoapp/tiny-clipboard?utm_source=demo",
                    sourceApp: "Google Chrome",
                    sourceBundleID: "com.google.Chrome",
                    byteSize: 55,
                    isPinned: true,
                    tags: ["docs"],
                    createdAt: now.addingTimeInterval(-3600),
                    lastUsedAt: now.addingTimeInterval(-120)
                ),
                ClipboardItem(
                    contentHash: ContentHasher.sha256(string: "#38BDF8", prefix: "text"),
                    type: .text,
                    textContent: "#38BDF8",
                    sourceApp: "Figma",
                    sourceBundleID: "com.figma.Desktop",
                    byteSize: 7,
                    tags: ["design"],
                    createdAt: now.addingTimeInterval(-180),
                    lastUsedAt: now.addingTimeInterval(-40)
                ),
                ClipboardItem(
                    contentHash: ContentHasher.sha256(string: #"{"app":"Clipo","searchLatencyUs":5,"dependencies":0,"tests":33,"languages":["en","zh-Hans","zh-Hant","ja"]}"#, prefix: "text"),
                    type: .text,
                    textContent: #"{"app":"Clipo","searchLatencyUs":5,"dependencies":0,"tests":33,"languages":["en","zh-Hans","zh-Hant","ja"]}"#,
                    sourceApp: "Xcode",
                    sourceBundleID: "com.apple.dt.Xcode",
                    byteSize: 109,
                    tags: ["dev"],
                    createdAt: now.addingTimeInterval(-420),
                    lastUsedAt: now.addingTimeInterval(-300)
                ),
                ClipboardItem(
                    id: imgID,
                    contentHash: ContentHasher.sha256(data: demoPNG, prefix: "image"),
                    type: .image,
                    imagePath: storedImg.imageRelativePath,
                    thumbPath: storedImg.thumbRelativePath,
                    sourceApp: "Clipo",
                    sourceBundleID: "com.clipo.app",
                    byteSize: storedImg.byteSize,
                    imageWidth: storedImg.width,
                    imageHeight: storedImg.height,
                    tags: ["shot"],
                    createdAt: now.addingTimeInterval(-720),
                    lastUsedAt: now.addingTimeInterval(-600)
                ),
                ClipboardItem(
                    contentHash: ContentHasher.sha256(string: "swift-snippet", prefix: "text"),
                    type: .text,
                    textContent: "clipo://capture-area?delay=3\nclipo://capture-window\nclipo://scroll?direction=horizontal",
                    sourceApp: "Terminal",
                    sourceBundleID: "com.apple.Terminal",
                    byteSize: 92,
                    tags: ["cli"],
                    createdAt: now.addingTimeInterval(-1200),
                    lastUsedAt: now.addingTimeInterval(-1200)
                ),
                ClipboardItem(
                    contentHash: ContentHasher.sha256(string: "cn-sample", prefix: "text"),
                    type: .text,
                    textContent: "Clipo — 极致轻量的剪贴板 + 全能截图/标注工具，支持拼音直搜与离线 OCR",
                    sourceApp: "Notes",
                    sourceBundleID: "com.apple.Notes",
                    byteSize: 88,
                    createdAt: now.addingTimeInterval(-2400),
                    lastUsedAt: now.addingTimeInterval(-2400)
                ),
                ClipboardItem(
                    contentHash: ContentHasher.sha256(string: "files-demo", prefix: "file"),
                    type: .file,
                    textContent: "/Applications/Clipo.app",
                    fileURLs: ["/Applications/Clipo.app"],
                    sourceApp: "Finder",
                    sourceBundleID: "com.apple.finder",
                    byteSize: 9_120_000,
                    createdAt: now.addingTimeInterval(-5400),
                    lastUsedAt: now.addingTimeInterval(-5400)
                )
            ]

            for item in items {
                try db.upsert(item)
            }

            let store = ClipboardStore(
                settings: settings,
                database: db,
                imageStore: imgStore,
                pasteService: pasteService
            )
            for item in items.reversed() {
                store.ingestLiveItem(item)
            }

            RunLoop.main.run(until: Date().addingTimeInterval(0.35))

            // 1. Light Mode Main Panel (Hex color swatch selected)
            store.selectedItemID = items[1].id
            store.isActionMenuOpen = false
            renderFramedWindow(
                view: ClipboardView(store: store).environment(\.colorScheme, .light),
                size: PanelController.panelSize,
                appearanceName: .aqua,
                backdropTop: NSColor(calibratedRed: 0.87, green: 0.91, blue: 0.97, alpha: 1.0),
                backdropBottom: NSColor(calibratedRed: 0.94, green: 0.92, blue: 0.96, alpha: 1.0),
                cornerRadius: 14,
                outputURL: outDir.appendingPathComponent("screenshot-light.png")
            )

            // 2. Dark Mode Main Panel with ⌘K Quick Actions open (JSON item selected)
            store.selectedItemID = items[2].id
            store.isActionMenuOpen = true
            store.actionMenuIndex = 3
            renderFramedWindow(
                view: ClipboardView(store: store).environment(\.colorScheme, .dark),
                size: PanelController.panelSize,
                appearanceName: .darkAqua,
                backdropTop: NSColor(calibratedRed: 0.13, green: 0.16, blue: 0.24, alpha: 1.0),
                backdropBottom: NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.14, alpha: 1.0),
                cornerRadius: 14,
                outputURL: outDir.appendingPathComponent("screenshot-dark-actions.png")
            )

            // 3. Preferences Window (Dark Mode)
            store.isActionMenuOpen = false
            let vm = SettingsViewModel()
            let demoServer = LanSyncServer(settings: settings)
            let settingsView = SettingsView(
                store: store,
                settings: settings,
                lanSyncServer: demoServer,
                viewModel: vm,
                onHotkeyChanged: { _ in true },
                onHotkeyRecordingChanged: { _ in },
                onScreenshotHotkeyChanged: { _ in true },
                onScrollScreenshotHotkeyChanged: { _ in true },
                onLaunchAtLoginChanged: { _ in },
                onUniformAllFloats: {},
                onArrangeAllFloats: {}
            ).environment(\.colorScheme, .dark)

            renderFramedWindow(
                view: settingsView,
                size: NSSize(width: 580, height: 520),
                appearanceName: .darkAqua,
                backdropTop: NSColor(calibratedRed: 0.14, green: 0.15, blue: 0.20, alpha: 1.0),
                backdropBottom: NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.13, alpha: 1.0),
                cornerRadius: 12,
                outputURL: outDir.appendingPathComponent("screenshot-settings.png")
            )

            // 4. Annotation Studio & Procedural Background Showcase (uses real AnnotationRenderer + Toolbar!)
            if let baseCG = NSImage(data: demoPNG)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                renderAnnotationShowcase(
                    baseImage: baseCG,
                    outputURL: outDir.appendingPathComponent("screenshot-annotation-editor.png")
                )
                renderQuickAccessAndFloatsShowcase(
                    sampleImage: baseCG,
                    outputURL: outDir.appendingPathComponent("screenshot-quick-access.png")
                )
            }

            print("Exported demo screenshots to \(outDir.path)")
        } catch {
            fputs("DemoScreenshotRenderer error: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func renderAnnotationShowcase(baseImage: CGImage, outputURL: URL) {
        let logicalSize = CGSize(width: 720, height: 450)
        let annotations: [AnnotationItem] = [
            // Spotlight cutout focusing on key metric card & redacted area
            AnnotationItem(
                tool: .spotlight,
                startPoint: CGPoint(x: 42, y: 126),
                endPoint: CGPoint(x: 344, y: 274)
            ),
            AnnotationItem(
                tool: .spotlight,
                startPoint: CGPoint(x: 390, y: 314),
                endPoint: CGPoint(x: 644, y: 358)
            ),
            // Secure blur redaction on sensitive API key line
            AnnotationItem(
                tool: .mosaic,
                startPoint: CGPoint(x: 392, y: 318),
                endPoint: CGPoint(x: 642, y: 356),
                lineWidth: AnnotationLineWidth.thick.rawValue,
                mosaicStyle: .secureBlur
            ),
            // Curved arrow pointing to key card
            AnnotationItem(
                tool: .arrow,
                startPoint: CGPoint(x: 416, y: 162),
                endPoint: CGPoint(x: 334, y: 196),
                color: .orange,
                lineWidth: AnnotationLineWidth.medium.rawValue,
                arrowStyle: .curved,
                curveControlOffset: -42
            ),
            // Capsule text callout
            AnnotationItem(
                tool: .text,
                startPoint: CGPoint(x: 424, y: 138),
                endPoint: CGPoint(x: 424, y: 138),
                color: .blue,
                textStyle: .roundedBox,
                text: "Spotlight + Curved Arrow",
                fontSize: 15
            ),
            // Monospaced code box callout
            AnnotationItem(
                tool: .text,
                startPoint: CGPoint(x: 392, y: 278),
                endPoint: CGPoint(x: 392, y: 278),
                color: .black,
                textStyle: .monospacedBox,
                text: "SecureBlur • Redacted",
                fontSize: 13
            ),
            // Step badges
            AnnotationItem(
                tool: .step,
                startPoint: CGPoint(x: 58, y: 142),
                endPoint: CGPoint(x: 58, y: 142),
                color: .red,
                lineWidth: AnnotationLineWidth.medium.rawValue,
                stepNumber: 1
            ),
            AnnotationItem(
                tool: .step,
                startPoint: CGPoint(x: 382, y: 336),
                endPoint: CGPoint(x: 382, y: 336),
                color: .purple,
                lineWidth: AnnotationLineWidth.medium.rawValue,
                stepNumber: 2
            ),
            // Emoji sticker
            AnnotationItem(
                tool: .emoji,
                startPoint: CGPoint(x: 644, y: 150),
                endPoint: CGPoint(x: 644, y: 150),
                text: "🚀",
                fontSize: 22
            )
        ]

        let renderer = AnnotationRenderer()
        guard let annotated = renderer.renderCompositeImage(
            baseImage: baseImage,
            annotations: annotations,
            logicalCanvasSize: logicalSize
        ) else { return }

        let bg = ScreenshotBackgroundSettings(
            preset: .lavender,
            padding: 46,
            cornerRadius: 16,
            shadowRadius: 28,
            aspectRatio: .auto
        )
        guard let framed = AnnotationRenderer.renderWithBackground(image: annotated, settings: bg) else { return }

        let state = AnnotationSessionState(initialTool: .arrow)
        state.arrowStyle = .curved
        state.toolLocked = true
        state.backgroundSettings = bg

        let toolbarView = AnnotationToolbarView(
            state: state,
            language: .en,
            showScrollCaptureButton: false,
            showEditorTransformButtons: true,
            onOCR: {},
            onQR: {},
            onRotate: {},
            onFlipH: {},
            onFlipV: {},
            onResizeHalf: {},
            onSavePreset: { _ in },
            onPin: {},
            onSave: {},
            onCancel: {},
            onCopyDone: {}
        )
        let toolbarRendered = renderSwiftUIToCGImage(
            toolbarView.padding(.horizontal, 14).padding(.vertical, 10),
            appearanceName: .darkAqua
        )!
        let toolbarNS = NSImage(cgImage: toolbarRendered.image, size: toolbarRendered.logicalSize)

        let showcaseSize = NSSize(width: 1080, height: 700)
        let view = ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.09, green: 0.10, blue: 0.14),
                    Color(red: 0.06, green: 0.07, blue: 0.10)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    Circle().fill(Color.red.opacity(0.85)).frame(width: 11, height: 11)
                    Circle().fill(Color.yellow.opacity(0.85)).frame(width: 11, height: 11)
                    Circle().fill(Color.green.opacity(0.85)).frame(width: 11, height: 11)
                    Spacer()
                    Text("Clipo Annotation Editor — Procedural Background & Pro Tools")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.75))
                    Spacer()
                    Text("960 × 600 px")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                Image(nsImage: NSImage(cgImage: framed, size: NSSize(width: 820, height: 506)))
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 860, maxHeight: 515)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 8)

                Image(nsImage: toolbarNS)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 1020, maxHeight: 112)
                    .padding(.bottom, 10)
            }
        }
        .frame(width: showcaseSize.width, height: showcaseSize.height)
        .environment(\.colorScheme, .dark)

        renderFramedWindow(
            view: view,
            size: showcaseSize,
            appearanceName: .darkAqua,
            backdropTop: NSColor(calibratedRed: 0.14, green: 0.12, blue: 0.24, alpha: 1.0),
            backdropBottom: NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.15, alpha: 1.0),
            cornerRadius: 14,
            outputURL: outputURL
        )
    }

    private static func renderQuickAccessAndFloatsShowcase(sampleImage: CGImage, outputURL: URL) {
        let size = NSSize(width: 920, height: 540)
        let imgNS = NSImage(cgImage: sampleImage, size: NSSize(width: 320, height: 200))

        let view = ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.10, green: 0.13, blue: 0.21),
                    Color(red: 0.07, green: 0.09, blue: 0.14)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Left: Stacked floating desktop notes with Morandi color headers
            VStack(alignment: .leading, spacing: 14) {
                demoFloatCard(
                    title: "API Endpoint",
                    headerColor: Color(red: 0.50, green: 0.62, blue: 0.72),
                    bodyText: "clipo://capture-area?delay=3\nclipo://capture-window\nclipo://scroll?direction=horizontal",
                    badge: "⌘T"
                )
                demoFloatCard(
                    title: "Design Token",
                    headerColor: Color(red: 0.73, green: 0.59, blue: 0.56),
                    bodyText: "#38BDF8  •  rgb(56, 189, 248)\nOpacity: 85%  •  Click-through ready",
                    badge: "Pin"
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 52)
            .padding(.leading, 48)

            // Center floating pill showcasing Desktop Icon Hider & Offline OCR
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "eye.slash.fill").foregroundStyle(Color.cyan)
                    Text("Hide Desktop Icons — Zero Finder Restart").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                }
                HStack(spacing: 8) {
                    Image(systemName: "text.viewfinder").foregroundStyle(Color.green)
                    Text("Offline Vision OCR & QR Code Detection").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                }
                HStack(spacing: 8) {
                    Image(systemName: "wifi").foregroundStyle(Color.orange)
                    Text("Offline LAN Sync (Mac ↔ Phone, up to 2 GB)").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.leading, 48)
            .padding(.bottom, 44)

            // Right bottom: Quick Access Overlay Preview Card
            VStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Image(nsImage: imgNS)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 280, height: 164)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75))

                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.black.opacity(0.65)))
                        .padding(8)
                }

                HStack(spacing: 5) {
                    Text("960 × 600")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.65))
                    Spacer()
                    ForEach(["doc.on.doc", "pencil", "pin", "text.viewfinder", "square.and.arrow.down"], id: \.self) { sym in
                        Image(systemName: sym)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 26, height: 24)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.12)))
                    }
                }
                .padding(.horizontal, 2)
            }
            .padding(10)
            .frame(width: 300)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(red: 0.16, green: 0.18, blue: 0.22).opacity(0.94)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.26), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 42)
            .padding(.bottom, 42)

            // Quick Access label badge positioned right above the preview card
            Text("Quick Access Overlay • Drag Out to Any App")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.9))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.accentColor.opacity(0.9)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 42)
                .padding(.bottom, 274)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, .dark)

        renderFramedWindow(
            view: view,
            size: size,
            appearanceName: .darkAqua,
            backdropTop: NSColor(calibratedRed: 0.11, green: 0.14, blue: 0.22, alpha: 1.0),
            backdropBottom: NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.11, alpha: 1.0),
            cornerRadius: 14,
            outputURL: outputURL
        )
    }

    private static func demoFloatCard(title: String, headerColor: Color, bodyText: String, badge: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(badge)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.black.opacity(0.22)))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(headerColor)

            Text(bodyText)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.white.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(red: 0.14, green: 0.15, blue: 0.19).opacity(0.95))
        }
        .frame(width: 340)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }

    private static func renderSwiftUIToCGImage<V: View>(_ view: V, appearanceName: NSAppearance.Name) -> (image: CGImage, logicalSize: NSSize)? {
        let appearance = NSAppearance(named: appearanceName)
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = appearance
        let fitted = hosting.fittingSize
        let size = NSSize(width: max(200, fitted.width), height: max(60, fitted.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        win.appearance = appearance
        win.isOpaque = false
        win.backgroundColor = .clear
        win.contentView = hosting
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))

        let scale: CGFloat = 2.0
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let cg = rep.cgImage else { return nil }
        return (cg, size)
    }

    private static func renderFramedWindow<V: View>(
        view: V,
        size: NSSize,
        appearanceName: NSAppearance.Name,
        backdropTop: NSColor,
        backdropBottom: NSColor,
        cornerRadius: CGFloat,
        outputURL: URL
    ) {
        let appearance = NSAppearance(named: appearanceName)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.appearance = appearance
        win.isOpaque = false
        win.backgroundColor = .clear

        let hosting = NSHostingView(rootView: view)
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: size)
        win.contentView = hosting
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))

        let scale: CGFloat = 2.0
        let winW = Int(size.width * scale)
        let winH = Int(size.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: winW,
            pixelsHigh: winH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        let padX: CGFloat = 36
        let padY: CGFloat = 34
        let canvasSize = NSSize(width: size.width + padX * 2, height: size.height + padY * 2)
        let outW = Int(canvasSize.width * scale)
        let outH = Int(canvasSize.height * scale)

        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: outW, height: outH,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let winCG = rep.cgImage else { return }

        ctx.scaleBy(x: scale, y: scale)

        let outerRect = CGRect(origin: .zero, size: canvasSize)
        let outerPath = CGPath(roundedRect: outerRect, cornerWidth: 18, cornerHeight: 18, transform: nil)
        ctx.saveGState()
        ctx.addPath(outerPath)
        ctx.clip()
        if let grad = CGGradient(
            colorsSpace: cs,
            colors: [backdropTop.cgColor, backdropBottom.cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: canvasSize.height),
                end: CGPoint(x: canvasSize.width, y: 0),
                options: []
            )
        }
        ctx.restoreGState()

        let targetRect = CGRect(x: padX, y: padY, width: size.width, height: size.height)
        let winPath = CGPath(roundedRect: targetRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -10),
            blur: 24,
            color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28)
        )
        ctx.addPath(winPath)
        ctx.setFillColor(appearanceName == .darkAqua
            ? CGColor(red: 0.12, green: 0.13, blue: 0.15, alpha: 1.0)
            : CGColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(winPath)
        ctx.clip()
        ctx.draw(winCG, in: targetRect)
        ctx.restoreGState()

        guard let finalCG = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: finalCG).representation(using: .png, properties: [:]) else {
            return
        }
        try? png.write(to: outputURL)
    }

    private static func makeDemoMockupPNG(width: Int, height: Int) -> Data {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        // Clean macOS-like app dashboard background for realistic annotation screenshots
        ctx.setFillColor(CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Top bar
        ctx.setFillColor(CGColor(red: 0.14, green: 0.17, blue: 0.23, alpha: 1))
        ctx.fill(CGRect(x: 0, y: height - 76, width: width, height: 76))
        ctx.setFillColor(CGColor(red: 0.95, green: 0.36, blue: 0.34, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 28, y: height - 46, width: 16, height: 16))
        ctx.setFillColor(CGColor(red: 0.98, green: 0.74, blue: 0.20, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 54, y: height - 46, width: 16, height: 16))
        ctx.setFillColor(CGColor(red: 0.19, green: 0.78, blue: 0.35, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 80, y: height - 46, width: 16, height: 16))

        // Left highlighted metric card (matches Spotlight cutout)
        let card1 = CGPath(roundedRect: CGRect(x: 56, y: 235, width: 400, height: 196), cornerWidth: 18, cornerHeight: 18, transform: nil)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.addPath(card1); ctx.fillPath()
        ctx.setStrokeColor(CGColor(red: 0.85, green: 0.88, blue: 0.93, alpha: 1))
        ctx.setLineWidth(2); ctx.addPath(card1); ctx.strokePath()

        ctx.setFillColor(CGColor(red: 0.14, green: 0.50, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 88, y: 376, width: 150, height: 18))
        ctx.setFillColor(CGColor(red: 0.11, green: 0.14, blue: 0.20, alpha: 1))
        ctx.fill(CGRect(x: 88, y: 316, width: 220, height: 34))
        ctx.setFillColor(CGColor(red: 0.56, green: 0.62, blue: 0.72, alpha: 1))
        ctx.fill(CGRect(x: 88, y: 278, width: 310, height: 14))
        ctx.fill(CGRect(x: 88, y: 256, width: 240, height: 14))

        // Right secondary panel + fake API key row (for SecureBlur demonstration)
        let card2 = CGPath(roundedRect: CGRect(x: 492, y: 80, width: 410, height: 351), cornerWidth: 18, cornerHeight: 18, transform: nil)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.addPath(card2); ctx.fillPath()
        ctx.setStrokeColor(CGColor(red: 0.85, green: 0.88, blue: 0.93, alpha: 1))
        ctx.setLineWidth(2); ctx.addPath(card2); ctx.strokePath()

        let bars: [(CGFloat, CGFloat, CGFloat)] = [
            (526, 360, 180), (526, 326, 300), (526, 294, 240), (526, 252, 330), (526, 218, 280), (526, 178, 200)
        ]
        for (i, b) in bars.enumerated() {
            ctx.setFillColor(i == 0 ? CGColor(red: 0.18, green: 0.22, blue: 0.30, alpha: 1) : CGColor(red: 0.76, green: 0.80, blue: 0.87, alpha: 1))
            ctx.fill(CGRect(x: b.0, y: b.1, width: b.2, height: 16))
        }

        // Sensitive key strip (in top-down coords y ~ 318..356 -> bottom-up y ~ 125..175)
        ctx.setFillColor(CGColor(red: 0.95, green: 0.92, blue: 0.92, alpha: 1))
        ctx.fill(CGRect(x: 522, y: 124, width: 332, height: 50))
        ctx.setFillColor(CGColor(red: 0.84, green: 0.25, blue: 0.25, alpha: 1))
        ctx.fill(CGRect(x: 540, y: 141, width: 280, height: 16))

        // Bottom left summary bar
        let card3 = CGPath(roundedRect: CGRect(x: 56, y: 80, width: 400, height: 120), cornerWidth: 18, cornerHeight: 18, transform: nil)
        ctx.setFillColor(CGColor(red: 0.91, green: 0.95, blue: 1.0, alpha: 1))
        ctx.addPath(card3); ctx.fillPath()
        ctx.setFillColor(CGColor(red: 0.12, green: 0.45, blue: 0.92, alpha: 0.85))
        ctx.fill(CGRect(x: 88, y: 152, width: 190, height: 18))
        ctx.setFillColor(CGColor(red: 0.40, green: 0.54, blue: 0.76, alpha: 0.8))
        ctx.fill(CGRect(x: 88, y: 118, width: 310, height: 14))

        let cg = ctx.makeImage()!
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!
    }
}
#endif
