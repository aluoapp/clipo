<div align="center">
  <img src="docs/assets/clipo-icon.png" width="112" height="112" alt="Clipo 应用图标" />

  <h1>Clipo</h1>

  <p>
    <strong>极致轻量的纯原生 Swift macOS 历史剪贴板 &amp; 专业截图/标注套件。</strong><br />
    零第三方依赖、微秒级模糊搜索、独立窗口纯净捕获与横/纵向滚动截图、程序化渐变背景美化、离线 OCR 与局域网手机互传。
  </p>

  <p>
    <a href="README.md">English</a> &nbsp;|&nbsp;
    <strong>简体中文</strong> &nbsp;|&nbsp;
    <a href="README.zh-TW.md">繁體中文</a> &nbsp;|&nbsp;
    <a href="README.ja.md">日本語</a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/macOS-13.0%2B-111111?style=flat-square&logo=apple&logoColor=white" alt="macOS 13+" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5.9+" />
    <img src="https://img.shields.io/badge/应用体积-~8.7%20MB-2ea44f?style=flat-square" alt="应用体积 ~8.7 MB" />
    <img src="https://img.shields.io/badge/外部依赖-0-007ACC?style=flat-square" alt="零外部依赖" />
    <img src="https://img.shields.io/badge/单元测试-33%20passed-success?style=flat-square" alt="33 项测试通过" />
    <img src="https://img.shields.io/badge/多语言-EN%20%7C%20简%20%7C%20繁%20%7C%20日本語-6f42c1?style=flat-square" alt="四语言支持" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" /></a>
  </p>
</div>

---

## 界面预览

<p align="center">
  <img src="docs/assets/screenshot-light.png" width="760" alt="Clipo 浅色模式 — 780×620 分栏面板、标签筛选与色值快捷预览" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-dark-actions.png" width="760" alt="Clipo 深色模式 — ⌘K 快捷动作菜单（JSON 格式化、文本转换、离线翻译、粘贴队列）" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-annotation-editor.png" width="760" alt="Clipo 标注编辑器 — 程序化渐变背景、聚光灯高亮、曲线箭头、强模糊脱敏、胶囊/代码框文字、步骤徽章与表情贴纸" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-quick-access.png" width="760" alt="Clipo 桌面悬浮便签与截后右下角 Quick Access 预览浮卡" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-settings.png" width="580" alt="Clipo 偏好设置 — 快捷键、截图、悬浮卡片、手机互传、存储与隐私" />
</p>

---

## 实测性能指标

基于 Apple Silicon（`Release` 构建，1,000 条历史记录实测）：

| 性能维度 | 实测结果 | 技术方案 |
| :--- | :---: | :--- |
| **安装包体积** | **~8.7 MB** | 100% 原生 Swift + SwiftUI + AppKit + SQLite + 系统框架（**0 外部依赖**） |
| **1,000 条模糊搜索** | **0.005 ms**（5 µs） | 零拷贝 ARM64 SIMD `memchr` + 轻量排序键（**比 SQLite 快最高 48 倍**） |
| **渐进输入检索延迟** | **44.7 µs** | 渐进式结果集剪枝 |
| **新复制增量入库** | **0.003 ms** | 全后台硬件 `ImageIO` 转码（主线程 `< 0.3 ms`）+ O(1) 内存直推 |
| **后台空闲 CPU** | **0.0%** | 自适应剪贴板轮询（活跃 `0.2s` → 空闲回落 `0.5s`） |
| **Retina 滚动拼接** | **~13 ms / 帧** | 直接灰度 `96 × H` 降采样 + `< 1 ms` 直出预览缩略图 |

---

## 核心特性

### 1. 历史剪贴板与全键盘交互
- **无焦点抢占浮窗（`780 × 620`）**：可在任意桌面与全屏 App 上方呼出，**原输入框不失焦**，回车直接粘贴回光标处。
- **毫秒级全能搜索**：支持模糊高亮、`@应用名` 筛选、`#标签` 筛选，以及**免切输入法中文拼音 / 首字母直搜**。
- **全格式支持**：文本与代码、十六进制色值（一键复制 RGB / HSL）、网页链接（浏览器打开 & 清理跟踪参数）、图片（懒加载 TIFF + PNG + file-url，兼容微信/Chrome/Electron/Slack）、多文件条目。
- **`⌘K` 快捷动作与粘贴队列**：JSON 美化/压缩/转义、`camelCase`/`snake_case`、大小写转换、单行压缩、Base64 / URL 编解码、**离线系统翻译**、**粘贴队列**、自定义标签与 **`⌘Z` 误删恢复**。
- **隐私安全**：自动跳过密码管理器 `Concealed`/`Transient` 内容、支持忽略通用剪贴板、自定义黑名单与**定时暂停监听**（15 分钟 / 1 小时 / 长期）。

### 2. 专业截图与横/纵向滚动捕获
- **区域截图（`⌥ A`）**：放大镜像素取色、窗口悬停自动识别、比例锁定（`Tab` 循环 Free / 16:9 / 4:3 / 1:1 / 3:2）、**延时倒计时截图**（3s / 5s）。
- **独立窗口纯净捕获**：悬停窗口时按 **`空格键`**（或从菜单栏触发），通过 `SCContentFilter(desktopIndependentWindow:)` 直接抓取带原生 Alpha 透明通道与可选阴影的独立窗口，**无底层重叠杂物**。
- **纵向 & 横向滚动长截图（`⌥ S`）**：吸顶/吸底自动识别、纹理加权 MAD 防白底误判、跨屏快滑自动重锚定、**横向滚动拼接模式**与 **Vision 位移配准兜底**（`VNTranslationalImageRegistrationRequest`）；直装版支持辅助功能自动滚动。
- **`SCShareableContent` 短时缓存**：显示器参数变更时自动失效，大幅降低冷启动呼出延迟。
- **无感隐藏桌面图标**：在 `.desktopIconWindow` 上方铺设壁纸级点击穿透覆盖层，**零重启 Finder、零闪屏**瞬间隐藏/恢复桌面图标。

### 3. 专业标注编辑器与程序化背景美化
- **全能标注工具**：选择、矩形、椭圆、**4 种箭头风格**（渐粗 / 直线 / 曲线 / 双向）、直线、画笔、荧光笔、**4 种脱敏风格**（马赛克 / 模糊 / **强模糊 SecureBlur** / **纯黑遮挡 Blackout**）、**聚光灯 Spotlight**、**6 种文字样式**（默认 / 描边 / 背景框 / 圆润 / 胶囊框 / 等宽代码框）、步骤徽章（自动连续重排）、**Emoji 贴纸**与 **图片贴图**（`I` 或直接 `⌘V` 粘贴叠加）。
- **高效编辑体验**：移动标注时自动吸附画布中心/边缘与其他元素并绘制 **对齐参考线**；支持 **工具锁定开关**（连续绘制）、**样式预设保存/复用** 与 **标注工程历史续编**。
- **程序化背景美化**：支持透明、纯色与 **11 套渐变预设**，自由调节边距、圆角、阴影与比例（Auto / 16:9 / 4:3 / 1:1 / 3:2）—— **零静态壁纸包膨胀**。
- **二次加工与多格式导出**：交互式 **裁切（Crop，含三分线）**、**旋转 90°**、**水平/垂直翻转**、**缩小 50%**；原生 `ImageIO` 导出 **PNG / HEIC / JPEG**，支持 **自定义文件名模板**（`{date}` / `{time}` / `{app}` / `{window}` / `{w}` / `{h}` / `{seq}`）。

### 4. Quick Access 预览浮卡 & 桌面悬浮便签（`⌘ T`）
- **截后右下角 Quick Access 预览浮卡**：最多堆叠 3 张，悬停暂停自动收起；支持直接拖拽 PNG 到任意软件，以及一键复制、标注编辑、置顶贴图、OCR、保存或关闭。
- **置顶悬浮便签卡片**：5 套精选标题栏配色、自由缩放、统一尺寸竖排吸附、**一键收纳为悬浮圆球（`−`）**、**点击穿透**、**透明度调节**，以及带 `AXDropVerifier` 兜底的全软件跨应用拖拽。

### 5. 离线 Vision OCR、二维码识别与局域网手机互传
- **离线 Vision OCR & 二维码/条码识别**：零联网，支持从截图、悬浮卡片或剪贴板图片直接提取文字与码值。
- **局域网离线互传（LAN Sync）**：同一 Wi-Fi 下 Mac ↔ 手机双向同步文字、图片与大文件流式传输（最高 2 GB），无需任何云端服务器。

---

## URL Scheme 自动化

可通过 Raycast、Alfred、快捷指令、BetterTouchTool 或终端直接触发：

| URL | 功能 |
| :--- | :--- |
| `clipo://capture-area` | 区域截图（支持 `?delay=3` 延时） |
| `clipo://capture-window` | 独立窗口纯净透明捕获 |
| `clipo://scroll` | 纵向滚动截图（加 `?direction=horizontal` 切为横向） |
| `clipo://ocr` | 启动屏幕 OCR 识别 |
| `clipo://toggle-desktop-icons` | 无感隐藏 / 显示桌面图标 |
| `clipo://toggle-floats` | 显示 / 隐藏全部悬浮卡片 |
| `clipo://history` | 呼出剪贴板主面板 |
| `clipo://settings` | 打开偏好设置 |

---

## 快捷键一览

| 快捷键 | 功能说明 |
| :--- | :--- |
| `⌥ V` | 呼出 / 隐藏 Clipo 浮窗 *（可自定义）* |
| `⌥ A` | 区域截图 *（悬停窗口按 `空格` 直接纯净捕获该窗口）* |
| `⌥ S` | 滚动长截图 *（区域截图时按 `S` 也可一键切换）* |
| `↑` / `↓` 或 `⌃P` / `⌃N` | 上下选择历史条目 |
| `Enter` / `⇧ Enter` | 直接粘贴 / 纯文本粘贴 |
| `⌘ 1` – `⌘ 9` | 一键速贴前 9 条记录 |
| `⌘ K` | 打开快捷动作菜单 |
| `⌘ C` / `⇧⌘ C` | 仅复制并关闭 / 复制不关窗 |
| `⌘ T` | 弹出为桌面置顶悬浮便签 |
| `⌘ P` | 置顶收藏 / 取消收藏 |
| `⌘ ⌫` / `⌘ Z` | 删除条目 / 撤销删除 |
| `⌘ O` / `⌘ S` | 打开链接或定位文件 / 另存图片 |
| `Tab` / `⇧ Tab` | 切换分类标签 *（截图选区态下切换比例锁定）* |
| `0`–`9`、`V`、`E`、`I` | 标注工具快捷键 *（聚光灯、形状、箭头、画笔、脱敏、文字、步骤、表情、贴图）* |
| `Esc` | 清空搜索 / 取消截图 / 隐藏浮窗 |

---

## 下载与构建

### 直接下载
前往 [**GitHub Releases**](https://github.com/aluoapp/tiny-clipboard/releases/latest) 下载最新 **`Clipo-v*-arm64.dmg`**（或 `.zip`），拖入 `/Applications` 即可使用。

```bash
# 如首次打开提示未公证开发者：
xattr -cr /Applications/Clipo.app
```

### 从源码构建（macOS 13+，仅需 Command Line Tools）
```bash
git clone https://github.com/aluoapp/tiny-clipboard.git
cd tiny-clipboard

# 运行全部 33 项单元测试与性能压测
make test

# 编译直装 Release 包（~8.7 MB）、替换 /Applications/Clipo.app 并自动启动
make install

# 编译 Mac App Store 沙盒版（dist/appstore/Clipo.app）
./scripts/bundle.sh appstore release
```

---

## 权限与双渠道构建

- **剪贴板监听与全局快捷键**：开箱即用，无需特殊权限。
- **屏幕录制**：区域截图、独立窗口纯净捕获与滚动长截图所需。
- **辅助功能**（仅直装版）：用于回车自动粘贴与滚动截图自动滚轮；未授权时自动降级为仅复制/手动滚动。
- **App Store 沙盒版（`-DAPP_STORE`）**：自动剥离 `CGEvent` 模拟按键并使用 security-scoped 书签持久化目录。

---

## 项目结构

```text
├── Config/                      # Info.plist（含 clipo:// Scheme）与 Direct/AppStore entitlements
├── Resources/                   # 应用图标源文件
├── Sources/
│   ├── TinyClipboardCore/       # 零依赖核心逻辑（33 项单测覆盖）
│   │   ├── Localization/        # 四语言热切换（EN / 简中 / 繁中 / 日本語）
│   │   ├── Models/              # ClipboardItem、AppSettings、ScreenshotModels、LanSyncModels
│   │   ├── Services/            # FastSearchEngine、ImageStitcher、FilenameTemplateEngine、
│   │   │                        # PrivacyFilter、TextTransformer、DiagnosticsExporter
│   │   └── Storage/             # DatabaseManager（SQLite WAL）、ImageStore、AnnotationHistoryStore、
│   │                            # WidgetSnapshotStore
│   └── TinyClipboard/           # 原生 AppKit + SwiftUI 应用层
│       ├── App/                 # AppDelegate、DemoScreenshotRenderer、main
│       ├── Services/            # ScreenCaptureService、DesktopIconHider、VisionOCRService、
│       │                        # SystemTranslationService、ImageExportService、ClipboardMonitor、
│       │                        # PasteService、PasteQueueManager、HotkeyManager、LanSyncServer
│       └── UI/                  # 主面板、FloatingCard、Screenshot/标注/QuickAccess、设置页
├── Tests/TinyClipboardCoreTests/# 33 项白盒单测与性能压测
└── scripts/                     # 图标生成、打包签名与发布脚本
```

## 开源协议

[MIT License](LICENSE)
