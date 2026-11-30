# AI 貼圖 (StickerAI) — iPhone App

用 AI 透過**對話**、**上載相片**或**影片**生成 WhatsApp 貼圖（**靜態 / 動態**），整好之後一鍵 **加到 WhatsApp**。

## 功能

| 功能 | 點做 |
|---|---|
| 💬 對話生成 | 用 Claude（`claude-opus-5-5`）理解你想要咩，構思貼圖內容、標題文字、emoji 同動畫 |
| 🖼️ 相片 → 貼圖 | Claude 睇相決定點整；手機本地用 Vision 去背（iOS 17 主體提取）、加白邊、加字 |
| 🎬 影片 → 動態貼圖 | Claude 睇影片關鍵畫面揀最精彩嘅 2.4 秒；每格本地去背，輸出動態 WebP |
| ✏️ 純文字 → 插畫貼圖 | Claude 直接畫 SVG 卡通貼圖，喺手機本地轉成圖片 |
| ✨ 動畫效果 | bounce、shake、pulse、wobble、float、spin、pop、jelly、heartbeat |
| 📦 貼圖包管理 | 靜態／動態貼圖包、封面、3–30 張檢查 |
| ➡️ 匯出 WhatsApp | 用 WhatsApp 官方第三方接口（Pasteboard + `whatsapp://stickerPack`） |

## 運作流程

```
用戶文字 / 相片 / 影片關鍵畫面
        │
        ▼
Claude Messages API（structured output：JSON 貼圖規格）
  reply · stickers[ source, caption, emojis, animation, video_start, svg … ]
        │
        ▼  （以下全部喺手機本地）
去背 (Vision) → 白色描邊 → 標題文字 → 動畫影格 → WebP 壓縮
  靜態 ≤100KB · 動態 ≤500KB · 512×512 · 封面 96×96 PNG
        │
        ▼
貼圖庫 → 貼圖包 → 加到 WhatsApp
```

## 點樣運行

需要：Mac + Xcode 15 或以上、**iPhone 實機（iOS 17+）**、已安裝 WhatsApp、Claude API Key。

```bash
brew install xcodegen
cd StickerAI
xcodegen            # 產生 StickerAI.xcodeproj
open StickerAI.xcodeproj
```

1. 喺 Xcode 揀 Target → *Signing & Capabilities*，揀你嘅 Team，將 Bundle Identifier 改成你自己嘅
   （**唔可以**包含 `WA.WAStickersThirdParty`，WhatsApp 會拒絕）。
2. 用實機 Run（模擬器唔支援 Vision 去背；去背失敗時會自動改用圓角相片）。
3. App 入面去「設定」貼上你嘅 Claude API Key（`sk-ant-…`，可以喺 platform.claude.com 申請）。
4. 喺「創作」同 AI 傾偈 → 撳貼圖加入貼圖包 → 喺「貼圖包」撳 **加到 WhatsApp**。

## 檔案結構

```
StickerAI/
├── project.yml                 XcodeGen 設定（SPM：SDWebImage + SDWebImageWebPCoder）
└── StickerAI/
    ├── App/                    App 入口、設定（Keychain 儲存 API Key）
    ├── Models/                 貼圖、貼圖包、對話、AI 回覆格式
    ├── Services/
    │   ├── ClaudeClient.swift      Claude Messages API（raw HTTP + structured output + 自動 fallback）
    │   ├── StickerDirector.swift   System prompt、JSON schema、相片／影片轉成 API 內容
    │   ├── StickerFactory.swift    去背 → 描邊 → 加字 → 動畫 → WebP（含檔案大小控制）
    │   ├── StickerAnimation.swift  動畫曲線（第一格永遠係完整畫面，符合 WhatsApp 要求）
    │   ├── MediaServices.swift     Vision 去背、影片抽格、SVG 轉圖
    │   ├── StickerStore.swift      本地貼圖庫同貼圖包
    │   └── WhatsAppExporter.swift  WhatsApp 匯出同驗證
    └── Views/                  SwiftUI：創作（對話）、貼圖包、設定
```

## WhatsApp 規定（App 已自動處理）

- 每包 3–30 張，全部靜態或者全部動態（每張貼圖都會同時存靜態同動態版本，所以可以加入任何一種包）
- 512×512 WebP；靜態 ≤ 100KB、動態 ≤ 500KB（自動降低質素／減少影格）
- 動態：每格 ≥ 8ms、總長 ≤ 10 秒、第一格要係完整畫面
- 封面 96×96 PNG ≤ 50KB；每張貼圖最多 3 個 emoji

## 注意事項

- **API Key 安全**：而家 Key 存喺手機 Keychain，適合自己用或者測試。如果要上架 App Store，
  請自己起一個後端代理（保管 Key、做用量限制），再喺「設定」將 Base URL 改去你嘅伺服器。
- **私隱**：文字、相片同影片關鍵畫面會傳送去 Claude API；去背、動畫、壓縮全部喺手機本地做。
- **插畫風格**：純文字生成係由 Claude 畫 SVG（卡通／扁平風格）。如果想要寫實風格 AI 圖像，
  可以喺 `StickerFactory` 加一個圖像生成模型做新嘅 `source`。
- 呢個環境冇 Xcode，所以程式碼未經編譯測試；第一次 build 如有細微錯誤，按 Xcode 提示修正即可。
