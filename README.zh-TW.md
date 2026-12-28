<div align="center">
  <img src="docs/assets/clipo-icon.png" width="112" height="112" alt="Clipo 應用圖示" />

  <h1>Clipo</h1>

  <p>
    <strong>極致輕量的純原生 Swift macOS 歷史剪貼簿 &amp; 專業截圖/標註套件。</strong><br />
    零第三方相依、微秒級模糊搜尋、獨立視窗純淨擷取與橫/縱向捲動截圖、程式化漸層背景美化、離線 OCR 與區域網路手機互傳。
  </p>

  <p>
    <a href="README.md">English</a> &nbsp;|&nbsp;
    <a href="README.zh-CN.md">简体中文</a> &nbsp;|&nbsp;
    <strong>繁體中文</strong> &nbsp;|&nbsp;
    <a href="README.ja.md">日本語</a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/macOS-13.0%2B-111111?style=flat-square&logo=apple&logoColor=white" alt="macOS 13+" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5.9+" />
    <img src="https://img.shields.io/badge/應用體積-~8.7%20MB-2ea44f?style=flat-square" alt="應用體積 ~8.7 MB" />
    <img src="https://img.shields.io/badge/外部相依-0-007ACC?style=flat-square" alt="零外部相依" />
    <img src="https://img.shields.io/badge/單元測試-33%20passed-success?style=flat-square" alt="33 項測試通過" />
    <img src="https://img.shields.io/badge/多語言-EN%20%7C%20簡%20%7C%20繁%20%7C%20日本語-6f42c1?style=flat-square" alt="四語言支援" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" /></a>
  </p>
</div>

---

## 介面預覽

<p align="center">
  <img src="docs/assets/screenshot-light.png" width="760" alt="Clipo 淺色模式 — 780×620 分欄面板、標籤篩選與色碼預覽" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-dark-actions.png" width="760" alt="Clipo 深色模式 — ⌘K 快捷動作選單" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-annotation-editor.png" width="760" alt="Clipo 標註編輯器 — 程式化漸層背景、聚光燈、曲線箭頭、強模糊遮蔽、文字膠囊/程式碼框與步驟徽章" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-quick-access.png" width="760" alt="Clipo 桌面懸浮便籤與右下角 Quick Access 預覽浮卡" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-settings.png" width="580" alt="Clipo 偏好設定" />
</p>

---

## 實測效能指標

基於 Apple Silicon（`Release` 建置，1,000 筆歷史紀錄）：

| 效能維度 | 實測結果 | 技術方案 |
| :--- | :---: | :--- |
| **安裝包體積** | **~8.7 MB** | 100% 原生 Swift + SwiftUI + AppKit + SQLite + 系統框架（**0 外部相依**） |
| **1,000 筆模糊搜尋** | **0.005 ms**（5 µs） | 零拷貝 ARM64 SIMD `memchr` + 輕量排序鍵 |
| **漸進輸入檢索延遲** | **44.7 µs** | 漸進式結果集剪枝 |
| **新複製增量入庫** | **0.003 ms** | 後台硬體 `ImageIO` 轉碼 + O(1) 記憶體直推 |
| **後台閒置 CPU** | **0.0%** | 自適應輪詢（活躍 `0.2s` → 閒置 `0.5s`） |
| **Retina 捲動拼接** | **~13 ms / 幀** | 灰階 `96 × H` 降採樣 + `< 1 ms` 直出縮圖預覽 |

---

## 核心特色

- **歷史剪貼簿與全鍵盤操作**：無焦點搶佔浮窗（`780 × 620`），支援模糊搜尋、`@應用名`、`#標籤`、拼音首字母直搜、色碼 RGB/HSL、`⌘K` 快捷動作（JSON 格式化、轉換、離線翻譯、貼上佇列）與 `⌘Z` 復原刪除。
- **專業截圖與橫/縱向捲動擷取**：區域截圖（`⌥ A`）、倒數延遲截圖、**獨立視窗純淨透明擷取（懸停按 `空白鍵`）**、**縱向/橫向捲動截圖（`⌥ S`）**（含 Vision 配準兜底與直裝版自動捲動）、`SCShareableContent` 短時快取，以及**零重啟 Finder 的無感隱藏桌面圖示**。
- **標註編輯器與程式化背景美化**：聚光燈 Spotlight、4 種遮蔽（馬賽克 / 模糊 / 強模糊 / 純黑遮蔽）、4 種箭頭（漸粗 / 直線 / 曲線 / 雙向）、6 種文字樣式、步驟徽章、Emoji 與圖片貼圖（`⌘V` 貼上）、對齊吸附參考線、工具鎖定、樣式預設、**11 套漸層/純色/透明背景美化**（邊距/圓角/陰影/比例）、裁切/旋轉/翻轉/縮放，以及原生 `ImageIO` 多格式匯出（PNG / HEIC / JPEG）與**檔名範本**。
- **Quick Access 預覽浮卡 & 桌面懸浮便籤（`⌘ T`）**：截圖後右下角滑出堆疊預覽卡片，支援直接拖放至任意軟體與一鍵動作；置頂便籤支援 5 套配色、統一大小排齊、收合圓球、**點擊穿透**與**透明度調整**。
- **離線 Vision OCR、QR 辨識與區網手機互傳（LAN Sync）**：零雲端、隱私安全，支援 Mac ↔ 手機雙向同步與最高 2 GB 串流傳檔。
- **URL Scheme 自動化**：支援 `clipo://capture-area?delay=3`、`clipo://capture-window`、`clipo://scroll?direction=horizontal`、`clipo://ocr`、`clipo://toggle-desktop-icons`、`clipo://toggle-floats`、`clipo://history`、`clipo://settings`。

---

## 安裝與建置

```bash
git clone https://github.com/aluoapp/tiny-clipboard.git
cd tiny-clipboard

# 執行全部 33 項單元測試與基準壓測
make test

# 建置直裝 Release（~8.7 MB）、安裝至 /Applications/Clipo.app 並啟動
make install

# 建置 Mac App Store 沙盒版
./scripts/bundle.sh appstore release
```

如需直接下載安裝包，請前往 [**GitHub Releases**](https://github.com/aluoapp/tiny-clipboard/releases/latest)（首次開啟若提示未公證，執行 `xattr -cr /Applications/Clipo.app`）。

## 授權條款

[MIT License](LICENSE)
