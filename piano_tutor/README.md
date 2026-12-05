# 🎹 Piano Tutor — 琴譜 → MIDI → 跟住彈

一個類似 Simply Piano 嘅練琴程式：

1. **讀取琴譜**：上載 PDF / 圖片 (PNG, JPG) / MusicXML / MIDI
2. **轉成 MIDI**：PDF 同圖片經 OMR (光學樂譜辨識) 轉成 MusicXML，再轉成 MIDI (可以按 `⬇ MIDI` 下載)
3. **跟住彈 (Wait mode)**：畫面顯示落緊嚟嘅音符同埋琴鍵；你彈啱目前要彈嘅音 (或者和弦入面每一個音)，
   程式先會行去下一步，並即時用顏色標示**下一步要撳邊幾隻琴鍵**。

## 功能

| 功能 | 說明 |
|---|---|
| 練習模式 (等你彈) | 停喺目前一步，直到你彈齊所有音；錯音會閃紅，計準確度 |
| 示範播放 | 自動播放成首歌，可以調速度 |
| 分手練習 | 雙手 / 右手 / 左手。單手練時，另一隻手會自動伴奏 |
| 下一步提示 | 目前要彈嘅鍵會亮起 (右手藍、左手綠)；再下一步嘅鍵有小圓點 |
| 🔊 提示 | 播放目前要彈嘅音 |
| 輸入方式 | **MIDI / USB 電子琴** (Web MIDI)、**咪高峰聽真鋼琴**、電腦鍵盤、滑鼠 / 觸控 |
| 內置練習曲 | 小星星、歡樂頌 (雙手)、C 大調音階 + 和弦 |

## 安裝同執行

```bash
cd piano_tutor
pip install -r requirements.txt
uvicorn backend.server:app --port 8000
```

然後用 **Chrome 或 Edge** 開 <http://localhost:8000>（Web MIDI 同咪高峰需要 Chrome / Edge，而且要用 `localhost` 或 https）。

### PDF / 圖片辨識 (OMR) 引擎

PDF 同圖片要先裝最少一個 OMR 引擎 (MusicXML 同 MIDI 唔需要)：

* **Audiveris** (建議，印刷琴譜最準)：
  從 <https://github.com/Audiveris/audiveris/releases> 下載安裝，
  然後設定 `AUDIVERIS_CMD` (例如 `export AUDIVERIS_CMD=/opt/audiveris/bin/Audiveris`)，
  或者確保 `audiveris` 喺 PATH 入面。程式會優先使用 Audiveris。
* **oemer** (純 Python，深度學習，主要為手機影相嘅琴譜而設)：
  `pip install oemer "onnxruntime==1.20.1"` (新版 onnxruntime 載入唔到佢個模型)。
  第一次用會自動下載模型；用 CPU 每頁大約要 5 分鐘。⚠️ 實測對電腦排版嘅乾淨 PDF 經常失敗，
  所以建議用 Audiveris。

> 💡 OMR 唔會 100% 準確。如果有琴譜嘅 MusicXML (例如 MuseScore 可以匯出)，直接上載會準確得多。

## 點樣用

1. 揀「內置練習曲」或者按「📄 上載琴譜」
2. 連接 MIDI 電子琴 (會自動偵測)，或者按「🎤 用咪聽真鋼琴」，或者用電腦鍵盤
   (`A W S E D F T G Y H U J K` = C 到高八度 C，`Z` / `X` 轉八度)
3. 跟住亮起嘅琴鍵彈；彈啱晒先會去下一步
4. 想先聽一次就揀「示範播放」

## 程式結構

```
piano_tutor/
├── backend/
│   ├── converter.py   # PDF/圖片 → (Audiveris | oemer) → MusicXML → (music21) → MIDI
│   └── server.py      # FastAPI: POST /api/convert，同埋提供前端網頁
└── frontend/
    ├── index.html, style.css
    └── js/
        ├── app.js       # 主程式：載入歌曲、練習 / 示範模式
        ├── midi-file.js # MIDI 檔解析 (計埋 tempo) 同匯出
        ├── lesson.js    # 將音符分組成「步」(同時開始 = 和弦)，追蹤下一步要彈邊啲鍵
        ├── view.js      # Canvas：落下音符 + 互動琴鍵
        ├── inputs.js    # Web MIDI、電腦鍵盤
        ├── mic.js       # 咪高峰音高偵測 (諧波顯著度 + onset，支援和弦)
        ├── synth.js     # Web Audio 鋼琴聲
        └── songs.js     # 內置練習曲
```

### 左右手點分？
* MIDI 有兩個或以上音軌：平均音高較高嘅音軌 = 右手，另一個 = 左手
  (MusicXML 鋼琴譜嘅高音譜 / 低音譜會變成兩個音軌)
* 只有一個音軌：中央 C (C4) 或以上 = 右手，以下 = 左手

### 咪高峰限制
咪高峰模式用 FFT 計每個音嘅基音 + 泛音能量，再過濾泛音同偵測起音，
單音同簡單和弦效果唔錯，但複雜和弦或者嘈雜環境會有誤差；所以咪高峰模式唔會計錯音。
用 MIDI 電子琴最準。
