<div align="center">
  <img src="docs/assets/clipo-icon.png" width="112" height="112" alt="Clipo App Icon" />

  <h1>Clipo</h1>

  <p>
    <strong>An ultra-lightweight, pure native Swift macOS clipboard manager &amp; pro screenshot/annotation suite.</strong><br />
    Zero third-party dependencies, microsecond fuzzy search, clean window &amp; scrolling capture, procedural background frames, offline OCR, and LAN phone sync.
  </p>

  <p>
    <strong>English</strong> &nbsp;|&nbsp;
    <a href="README.zh-CN.md">简体中文</a> &nbsp;|&nbsp;
    <a href="README.zh-TW.md">繁體中文</a> &nbsp;|&nbsp;
    <a href="README.ja.md">日本語</a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/macOS-13.0%2B-111111?style=flat-square&logo=apple&logoColor=white" alt="macOS 13+" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5.9+" />
    <img src="https://img.shields.io/badge/App%20Size-~8.7%20MB-2ea44f?style=flat-square" alt="App Size ~8.7 MB" />
    <img src="https://img.shields.io/badge/Dependencies-0-007ACC?style=flat-square" alt="Zero Dependencies" />
    <img src="https://img.shields.io/badge/Tests-33%20passed-success?style=flat-square" alt="33 Tests Passed" />
    <img src="https://img.shields.io/badge/i18n-EN%20%7C%20简%20%7C%20繁%20%7C%20日本語-6f42c1?style=flat-square" alt="4 Languages" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" /></a>
  </p>
</div>

---

## Screenshots

<p align="center">
  <img src="docs/assets/screenshot-light.png" width="760" alt="Clipo Light Mode — 780×620 split view with tags and hex color preview" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-dark-actions.png" width="760" alt="Clipo Dark Mode — ⌘K Quick Actions with JSON formatting, transforms, translation, and paste queue" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-annotation-editor.png" width="760" alt="Clipo Annotation Editor — Procedural gradient background, Spotlight, Curved Arrow, SecureBlur, Capsule & Code Box Text, Step Badges, and Emoji" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-quick-access.png" width="760" alt="Clipo Floating Cards & Quick Access Overlay — Stacked desktop notes, drag-out preview card, desktop icon hider, offline OCR, and LAN sync" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-settings.png" width="580" alt="Clipo Preferences — Hotkeys, Screenshots, Floating Cards, Phone Sync, Storage, and Privacy" />
</p>

---

## Performance Benchmarks

Measured on Apple Silicon (`Release` build, 1,000 history items):

| Metric | Measured Result | Implementation |
| :--- | :---: | :--- |
| **Bundle Size** | **~8.7 MB** | 100% native Swift + SwiftUI + AppKit + SQLite + Apple frameworks (**0 external deps**) |
| **1,000-item Fuzzy Search** | **0.005 ms** (5 µs) | Zero-copy ARM64 SIMD `memchr` + precomputed sort keys (**up to 48× faster than SQLite**) |
| **Incremental Typing Latency** | **44.7 µs** | Progressive result-set narrowing |
| **Live Capture Ingest** | **0.003 ms** | Background hardware `ImageIO` transcoding (`< 0.3 ms` main thread) + O(1) RAM push |
| **Idle CPU** | **0.0%** | Adaptive clipboard polling (`0.2s` active → `0.5s` idle) |
| **Retina Scrolling Stitch** | **~13 ms / frame** | Direct grayscale `96 × H` downsampling + `< 1 ms` direct-to-thumbnail preview |

---

## Core Features

### 1. Clipboard History & Keyboard-First Workflow
- **Non-activating floating panel (`780 × 620`)**: Appears over any Space or full-screen app **without stealing focus** from your active editor. Hit `Enter` to paste straight back to the cursor.
- **Ultra-fast search**: Supports fuzzy highlighting, `@app` source filtering (`@xcode`, `@chrome`), `#tag` filtering, and **Chinese Pinyin / initials** without switching IME.
- **Rich format support**: Text & code snippets, Hex colors (`#38BDF8` → copy RGB/HSL), URLs (browser open & tracking-param stripping), images (lazy TIFF + PNG + file-URL compatibility for WeChat/Chrome/Electron/Slack), and multi-file entries.
- **`⌘K` Quick Actions & Paste Queue**: JSON beautify/minify/escape, `camelCase`/`snake_case`, uppercase/lowercase, single-line trim, Base64 & URL encode, **offline system translation**, **Paste Queue**, `#tag` organization, and **`⌘Z` delete undo**.
- **Privacy first**: Automatically ignores `Concealed`/`Transient` entries (1Password, Bitwarden, Keychain, KeePassXC), optional Universal Clipboard skip, custom app blocklist, and **timed capture pause** (15m / 1h / indefinite).

### 2. Pro Screenshot & Scrolling Capture
- **Area Screenshot (`⌥ A`)**: Pixel-level magnifier with Hex color copy, window hover detection, aspect-ratio lock (`Tab` cycles Free / 16:9 / 4:3 / 1:1 / 3:2), and **delayed capture** (3s / 5s countdown).
- **Clean Independent Window Capture**: Press **`Space`** while hovering a window (or pick from the menu bar) to capture it cleanly with its native alpha channel and optional drop shadow via `SCContentFilter(desktopIndependentWindow:)` — zero overlapping background clutter.
- **Vertical & Horizontal Scrolling Capture (`⌥ S`)**: Live stitching with sticky header/footer detection, textured-row MAD verification (prevents white-margin false locks), automatic `.noMatch` recovery, **horizontal scroll mode**, and **Vision registration fallback** (`VNTranslationalImageRegistrationRequest`). Includes Accessibility-backed auto-scroll in Direct builds.
- **SCShareableContent Cache**: Short-TTL content cache invalidated on display changes for snappy capture startup.
- **Instant Hide Desktop Icons**: Zero-flicker wallpaper overlay above `.desktopIconWindow` — hides/restores desktop icons instantaneously without restarting Finder.

### 3. Annotation Editor & Procedural Background Frames
- **Full toolset**: Select, Rectangle, Ellipse, **4 Arrow styles** (Tapered, Straight, Curved, Double), Line, Pen, Highlighter, **4 Redaction styles** (Pixelate, Blur, **SecureBlur**, **Blackout**), **Spotlight** cutout highlight, **6 Text styles** (Plain, Outline, Box, Rounded, Capsule, Monospaced Code Box), Step badges (auto-renumbering), **Emoji stickers**, and **Image stickers** (`I` or `⌘V` paste).
- **Smart ergonomics**: Alignment **snapping guides** (canvas center/edges & sibling edges), **tool lock toggle** for continuous drawing, **persistent style presets**, and **editable annotation project history**.
- **Procedural Background Beautification**: Wrap screenshots in transparent, solid, or **11 built-in gradients** with adjustable padding, corner radius, drop shadow, and aspect ratios (`Auto`, `16:9`, `4:3`, `1:1`, `3:2`) — zero bundled wallpaper bloat.
- **Image transforms & multi-format export**: Interactive **Crop** (with rule-of-thirds), **Rotate 90°**, **Flip H/V**, **Resize 50%**, native `ImageIO` export to **PNG / HEIC / JPEG**, and **filename templates** (`{date}`, `{time}`, `{app}`, `{window}`, `{w}`, `{h}`, `{seq}`).

### 4. Quick Access Overlay & Floating Desktop Cards (`⌘ T`)
- **Quick Access Preview Card**: Slides into the bottom-right corner after capture (stacks up to 3, pauses auto-dismiss on hover). Drag out straight to any app, or one-click Copy, Edit, Pin, OCR, Save, or Close.
- **Always-on-top Floating Cards**: Pin text, links, colors, images, or files above all apps with **5 color header palettes**, corner resizing, **uniform snap-stack alignment**, **collapsible floating orb (`−`)**, **click-through mode**, **opacity adjustment**, and cross-app drag-and-drop (with `AXDropVerifier` fallback for Electron apps).

### 5. Offline Vision OCR, QR Codes & LAN Phone Sync
- **Offline Vision OCR & Barcode/QR Detection**: Zero-upload text and QR/barcode recognition directly from screenshots, floating cards, or clipboard images.
- **Offline LAN Phone Sync**: Direct Wi-Fi pairing with bidirectional Mac ↔ phone text, image, and streaming file transfers (up to 2 GB) with zero cloud servers.

---

## URL Scheme Automation

Trigger Clipo from Raycast, Alfred, Shortcuts, BetterTouchTool, or Terminal:

| URL | Action |
| :--- | :--- |
| `clipo://capture-area` | Start area screenshot (`?delay=3` optional) |
| `clipo://capture-window` | Start clean independent window capture |
| `clipo://scroll` | Start vertical scrolling capture (`?direction=horizontal` for horizontal) |
| `clipo://ocr` | Launch screen OCR capture |
| `clipo://toggle-desktop-icons` | Visually hide / restore desktop icons |
| `clipo://toggle-floats` | Show / hide all floating desktop cards |
| `clipo://history` | Open Clipo clipboard panel |
| `clipo://settings` | Open Preferences |

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌥ V` | Toggle Clipo clipboard panel *(customizable)* |
| `⌥ A` | Area screenshot *(hover window + `Space` for clean window capture)* |
| `⌥ S` | Scrolling screenshot *(press `S` during area capture to switch)* |
| `↑` / `↓` or `⌃P` / `⌃N` | Navigate history items |
| `Enter` / `⇧ Enter` | Paste item / Paste as plain text |
| `⌘ 1` – `⌘ 9` | Quick paste top 9 items |
| `⌘ K` | Open Quick Actions menu |
| `⌘ C` / `⇧⌘ C` | Copy & close / Copy keeping panel open |
| `⌘ T` | Pin item as floating desktop card |
| `⌘ P` | Favorite / pin item inside history |
| `⌘ ⌫` / `⌘ Z` | Delete item / Undo last deletion |
| `⌘ O` / `⌘ S` | Open link or reveal file / Save image |
| `Tab` / `⇧ Tab` | Switch category tabs *(or cycle aspect ratio during screenshot)* |
| `0`–`9`, `V`, `E`, `I` | Annotation tools *(Spotlight, Shapes, Arrow, Pen, Mosaic, Text, Step, Emoji, Image)* |
| `Esc` | Clear search / Cancel capture / Hide panel |

---

## Build & Install

### Prebuilt Release
Download the latest **`Clipo-v*-arm64.dmg`** (or `.zip`) from [**GitHub Releases**](https://github.com/aluoapp/tiny-clipboard/releases/latest) and drag **Clipo.app** to `/Applications`.

```bash
# If macOS Gatekeeper warns on ad-hoc signed builds:
xattr -cr /Applications/Clipo.app
```

### Build from Source (macOS 13+, Command Line Tools only)
```bash
git clone https://github.com/aluoapp/tiny-clipboard.git
cd tiny-clipboard

# Run all 33 unit tests & performance benchmarks
make test

# Build Direct Release bundle (~8.7 MB), install to /Applications/Clipo.app, and launch
make install

# Build Mac App Store sandboxed bundle (dist/appstore/Clipo.app)
./scripts/bundle.sh appstore release
```

---

## Permissions & Dual Build Channels

- **Clipboard history & global hotkeys**: Ready out of the box (no permissions required).
- **Screen Recording**: Required for area, clean window, and scrolling screenshots.
- **Accessibility** *(Direct build only)*: Enables `Enter` auto-paste and auto-scrolling. Gracefully degrades to copy-only / manual scroll if not granted.
- **App Store sandbox (`-DAPP_STORE`)**: Automatically strips `CGEvent` injection and uses security-scoped bookmarks for custom save directories.

---

## Project Structure

```text
├── Config/                      # Info.plist (incl. clipo:// scheme) & Direct/AppStore entitlements
├── Resources/                   # Source icon asset
├── Sources/
│   ├── TinyClipboardCore/       # Zero-dependency core logic (33 unit tests)
│   │   ├── Localization/        # en / zh-Hans / zh-Hant / ja hot-switching
│   │   ├── Models/              # ClipboardItem, AppSettings, ScreenshotModels, LanSyncModels
│   │   ├── Services/            # FastSearchEngine, ImageStitcher, FilenameTemplateEngine,
│   │   │                        # PrivacyFilter, TextTransformer, DiagnosticsExporter
│   │   └── Storage/             # DatabaseManager (SQLite WAL), ImageStore, AnnotationHistoryStore,
│   │                            # WidgetSnapshotStore
│   └── TinyClipboard/           # Native AppKit + SwiftUI app layer
│       ├── App/                 # AppDelegate, DemoScreenshotRenderer, main
│       ├── Services/            # ScreenCaptureService, DesktopIconHider, VisionOCRService,
│       │                        # SystemTranslationService, ImageExportService, ClipboardMonitor,
│       │                        # PasteService, PasteQueueManager, HotkeyManager, LanSyncServer
│       └── UI/                  # Main panel, FloatingCard, Screenshot/Annotation/QuickAccess, Settings
├── Tests/TinyClipboardCoreTests/# 33 white-box unit tests & benchmarks
└── scripts/                     # Icon generators, bundle/signing & release scripts
```

## License

[MIT License](LICENSE)
