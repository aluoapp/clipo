<div align="center">
  <img src="docs/assets/clipo-icon.png" width="112" height="112" alt="Clipo アプリアイコン" />

  <h1>Clipo</h1>

  <p>
    <strong>超軽量な純ネイティブ Swift製 macOS クリップボード履歴 &amp; スクリーンショット/注釈スイート。</strong><br />
    外部依存ゼロ、マイクロ秒検索、ウィンドウ単体クリーン撮影＆縦横スクロール撮影、グラデーション背景フレーム、オフライン OCR、LAN スマホ同期に対応。
  </p>

  <p>
    <a href="README.md">English</a> &nbsp;|&nbsp;
    <a href="README.zh-CN.md">简体中文</a> &nbsp;|&nbsp;
    <a href="README.zh-TW.md">繁體中文</a> &nbsp;|&nbsp;
    <strong>日本語</strong>
  </p>

  <p>
    <img src="https://img.shields.io/badge/macOS-13.0%2B-111111?style=flat-square&logo=apple&logoColor=white" alt="macOS 13+" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5.9+" />
    <img src="https://img.shields.io/badge/アプリ容量-~8.7%20MB-2ea44f?style=flat-square" alt="アプリ容量 ~8.7 MB" />
    <img src="https://img.shields.io/badge/外部依存-0-007ACC?style=flat-square" alt="外部依存ゼロ" />
    <img src="https://img.shields.io/badge/テスト-33%20passed-success?style=flat-square" alt="33 テスト通過" />
    <img src="https://img.shields.io/badge/多言語-EN%20%7C%20簡%20%7C%20繁%20%7C%20日本語-6f42c1?style=flat-square" alt="4言語対応" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" /></a>
  </p>
</div>

---

## スクリーンショット

<p align="center">
  <img src="docs/assets/screenshot-light.png" width="760" alt="Clipo ライトモード" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-dark-actions.png" width="760" alt="Clipo ダークモード — ⌘K クイックアクション" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-annotation-editor.png" width="760" alt="Clipo 注釈エディタ — グラデーション背景・スポットライト・曲線矢印・強ぼかし・テキスト枠" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-quick-access.png" width="760" alt="Clipo フローティングカード & Quick Access プレビュー" />
</p>

<p align="center">
  <img src="docs/assets/screenshot-settings.png" width="580" alt="Clipo 設定画面" />
</p>

---

## パフォーマンス実測値

Apple Silicon（`Release` ビルド、履歴 1,000 件）:

| 項目 | 実測値 | 技術 |
| :--- | :---: | :--- |
| **アプリ容量** | **~8.7 MB** | 100% ネイティブ Swift + SwiftUI + AppKit + SQLite（**外部依存 0**） |
| **1,000 件あいまい検索** | **0.005 ms**（5 µs） | ARM64 SIMD `memchr` + 事前ソートキー |
| **逐次入力レイテンシ** | **44.7 µs** | 候補集合の段階的絞り込み |
| **新規コピー取り込み** | **0.003 ms** | バックグラウンド `ImageIO` 変換 + O(1) 差分追加 |
| **待機時 CPU** | **0.0%** | 適応型ポーリング（`0.2s` ↔ `0.5s`） |
| **Retina スクロール結合** | **~13 ms / フレーム** | `96 × H` グレースケール縮小 + `< 1 ms` プレビュー描画 |

---

## 主な機能

- **クリップボード履歴 & キーボード操作**：フォーカスを奪わないフローティングパネル（`780 × 620`）、あいまい検索、`@アプリ名`、`#タグ`、ピンイン検索、カラーコード変換、`⌘K` クイックアクション（JSON 整形・変換・オフライン翻訳・ペーストキュー）、`⌘Z` 削除取り消し。
- **高機能スクリーンショット**：範囲撮影（`⌥ A`）、遅延撮影、**ウィンドウ単体クリーン撮影（ホバー中 `Space` キー）**、**縦横スクロール撮影（`⌥ S`、Vision 位置合わせフォールバック付き）**、`SCShareableContent` キャッシュ、**Finder 再起動不要のデスクトップアイコン非表示**。
- **注釈エディタ & 背景フレーム**：スポットライト、4 種モザイク/ぼかし（ピクセル / ぼかし / 強ぼかし / 黒塗り）、4 種矢印、6 種テキスト枠、ステップ番号、絵文字＆画像スタンプ（`⌘V` 貼り付け）、スナップガイド、ツール固定、スタイルプリセット、**11 種グラデーション/単色/透過背景**、切り抜き・回転・反転・50% 縮小、**PNG/HEIC/JPEG 出力**＆**ファイル名テンプレート**。
- **Quick Access プレビュー & フローティングカード（`⌘ T`）**：撮影後に右下へカード表示しそのまま他アプリへドラッグ可能。ピン留めカードは 5 色パレット、整列、オーブ収納、**クリックスルー**、**透過度調整**に対応。
- **オフライン Vision OCR / QR 読み取り & LAN スマホ同期**：クラウド不要でテキスト・QR 抽出および最大 2 GB の双方向ファイル転送に対応。
- **URL スキーム**：`clipo://capture-area?delay=3`、`clipo://capture-window`、`clipo://scroll?direction=horizontal`、`clipo://ocr`、`clipo://toggle-desktop-icons`、`clipo://toggle-floats`、`clipo://history`、`clipo://settings`。

---

## ビルド・インストール

```bash
git clone https://github.com/aluoapp/tiny-clipboard.git
cd tiny-clipboard

# 33 件のユニットテストを実行
make test

# 直装版 Release（~8.7 MB）を /Applications/Clipo.app にインストールして起動
make install

# Mac App Store サンドボックス版をビルド
./scripts/bundle.sh appstore release
```

ビルド済み DMG/ZIP は [**GitHub Releases**](https://github.com/aluoapp/tiny-clipboard/releases/latest) からダウンロードできます（初回起動時に警告が出る場合は `xattr -cr /Applications/Clipo.app`）。

## ライセンス

[MIT License](LICENSE)
