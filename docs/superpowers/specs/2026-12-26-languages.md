# 介面語言：設計

狀態：使用者已決定移除其他語系（2026-12-26），已實作。術語見 [glossary.md](glossary.md)。

## 目標

app 的介面只支援英文（`en`）與繁體中文（`zh-Hant`）。繁中譯文採用台灣用語，由上游的簡中譯文對照英文改寫而成。

### 不做

- 其他語系，包含只隱藏而不移除：使用者只需要這兩種。
- 香港用語的版本：香港的系統語言也使用同一份繁中譯文。
- 簡中使用者自動改成繁中，或任何語言設定的遷移：fork 只有使用者自己使用，重新選擇一次即可。
- `website/` 與上游文件的翻譯。

## 和上游文件的差異

上游文件不修改，以下以本文件為準：

| 上游文件 | 上游的描述 | fork |
|---|---|---|
| [standards.md](../../standards.md#localization) | 支援英文與八種翻譯，包含簡中 | 只有英文與繁中 |
| [settings-file.md](../../features/settings-file.md) | `general.language` 有九個值 | 只接受 `"en"` 與 `"zh-Hant"` |
| [emoji.md](../../features/emoji.md) | 表情符號關鍵字有八種語言，`zh-CN` 使用 `zh-Hans` | 只有 `zh-Hant`；其他語言只搜尋英文關鍵字 |

聽寫與快速動作可選的語言是辨識或翻譯的對象，不是介面語言，不受影響。辨識其他 app 在地化名稱的邏輯（[launcher.md](../../features/launcher.md) 的 `SystemLanguages`）也不變，仍會讀取簡中與其他語言的名稱。

## 已知差異

以下文字由上游寫死為英文，不在字串目錄中，選繁中時仍顯示英文。翻譯它們需要修改上游的程式碼，這次不改：

- 計算機答案下方的單位名稱，例如 Kilometers、Celsius（`CalcUnitCatalog.swift`）。
- 設定的延伸功能頁的 Developer Mode 區段（`ExtensionsSettingsView.swift`）。

## 行為規則

- **第一次啟動**：依系統的第一個偏好語言決定。繁中（`zh-Hant`、`zh-TW`、`zh-HK`，不分地區）使用繁中，其他語言一律使用英文，不看第二個以後的偏好語言。
- **已儲存的語言被移除**：以英文啟動，啟動時把儲存的值改寫為 `en`。已儲存 `zh-Hans` 也是如此，即使系統語言是繁中；要用繁中時在設定的「一般」頁選擇「繁體中文」，重新啟動後生效。原因：系統的語言比對不會用繁中代替簡中，而已儲存的選擇優先於系統語言。
- **`settings.json` 的 `general.language`**：已移除的語言和其他無效值的處理相同，會提示這個設定的值無法使用，並保留這台 Mac 目前的語言；檔案中的其他設定照常套用。地區寫法（例如 `zh-TW`）也不接受。
- **備份檔**：其中的語言已移除時略過這一項，保留目前的語言，其他設定照常還原。
- **表情符號搜尋**：繁中關鍵字由 `Scripts/gen-emoji.js` 從 CLDR 的 `zh-Hant` 資料產生，不手改。

## 移除語系後的建置

Xcode 與 SwiftPM 的增量建置不會刪除舊的 `.lproj` 與表情符號關鍵字，產物會殘留已移除的語系，E8 的測試也會因此失敗。移除語系後（包含合併上游之後），先對測試用的建置目錄執行一次 clean，再測試：

```fish
xcodebuild clean -project Tinycast.xcodeproj -scheme Tinycast -destination "platform=macOS,arch=arm64" -derivedDataPath build/DerivedData -quiet
```

安裝用的版本不必另外處理，[tdd.md §7](../../tdd.md#7-建置與安裝日常版本) 的建置指令每次都會先 clean。

## 翻譯規則

- 對照英文原文翻譯，不直接做簡繁字元轉換。
- macOS 有固定譯名的功能沿用 macOS 繁中版的用詞，讓說明和「系統設定」中看到的文字一致。
- 引號用「」，內層用『』。中文與英文、數字之間空一格。稱呼用「你」。
- 格式符號的種類、數量與順序要和英文相容，由 `Scripts/check-localizations.js` 檢查。

術語對照，同一概念在整個 app 使用相同譯法：

| 英文 | 繁中 | 說明 |
|---|---|---|
| file／folder／document | 檔案／資料夾／文件 | macOS 權限名稱「檔案和檔案夾」除外 |
| Copy／Duplicate／a copy | 拷貝／複製／副本 | 和 macOS 相同，用來區分兩種動作 |
| Undo／Restore／Reset | 還原／回復／重設 | |
| open／turn on／enable | 打開／開啟／啟用 | |
| shortcut、hotkey | 快速鍵 | |
| Apple Shortcuts | 捷徑 | Apple 的 app |
| Compact Shortcuts | 精簡模式快捷項目 | 精簡模式下的按鈕，不是鍵盤快速鍵 |
| quicklink／snippet／note | 快速連結／文字片段／筆記 | |
| action／quick action／system action | 動作／快速動作／系統動作 | |
| command／instructions | 指令／指示 | 指示是給 AI 模型的文字 |
| script／extension | 腳本／延伸功能 | |
| launcher／root search／fallbacks | 啟動器／主搜尋／備用動作 | |
| window／display／screen | 視窗／顯示器／螢幕 | |
| layout／room／space | 佈局／房間／空間 | |
| menu bar／sidebar／widget | 選單列／側邊欄／小工具 | |
| default／preset | 預設／預設組合 | |
| favorites／pinned | 喜好項目／已釘選 | |
| clipboard／Clipboard History | 剪貼簿／剪貼簿歷史記錄 | |
| import／export／backup | 匯入／匯出／備份 | |
| sign in／account | 登入／帳號 | |
| provider／server／connection | 供應商／伺服器／連線 | |
| chat／conversation／message／prompt | 聊天／對話／訊息／提示詞 | |
| usage／limit／token | 用量／額度／token | 登入憑證的 token 譯為權杖 |
| calendar event／meeting | 行程／會議 | |
| access／permission | 取用、取用權限／權限 | access 當動詞時譯為取用，當名詞時譯為取用權限 |
| library | 文字片段庫，或依語意改寫 | 只有文字片段的畫面標題譯為文字片段庫，其他句子不譯出 library（例如「已存在」） |
| database | 資料庫 | 只用於真正的 database，不用來譯 library |
| Restart | 重新啟動 | macOS 用詞的例外：macOS 重新啟動電腦時稱為「重新開機」，但系統動作和延伸功能的程序重啟共用同一個 key，只能有一種譯法 |
| Activate（選單項目） | 執行 | |
| X of Y（進度、用量） | X／Y | |
| argument／variable／placeholder | 參數／變數／預留位置 | |
| support | 支援；贊助 Tinycast 時為支持 | |

系統名稱：輔助使用（Accessibility）、完全取用磁碟（Full Disk Access）、隱私權與安全性、輸入監控、裝置控制和資料取用、鑰匙圈、幕前調度（Stage Manager）、垃圾桶、快速查看（Quick Look）、大寫鎖定（Caps Lock）、變更鍵（Modifier Keys）。

## 驗收範例

| 編號 | 情境 | 預期結果 |
|---|---|---|
| E1 | 打開語言選單 | 只有「English」與「繁體中文」 |
| E2 | 第一次啟動，系統語言是 `zh-Hant-TW`、`zh-Hant-HK` 或 `zh-TW` | 使用繁中 |
| E3 | 第一次啟動，系統語言依序是 `it-IT`、`zh-Hant-TW` | 使用英文 |
| E4 | 已儲存 `de`，系統語言是繁中 | 以英文啟動，不當機，之後可以改選繁中 |
| E5 | 已儲存 `zh-Hans`，系統語言是繁中 | 同 E4 |
| E6 | `settings.json` 的 `general.language` 是 `"de"` 或 `"zh-Hans"` | 值被拒絕，保留目前的語言 |
| E7 | 系統語言是繁中，在表情符號搜尋輸入「貓」或 `cat` | 都找得到 🐱 |
| E8 | 檢查建置出的 app 與計算機的 bundle | 只有英文與繁中的資源 |

## 實機驗證結果

2026-12-26，M2，macOS 27.3.1，系統語言 `zh-Hant-TW`，Debug 建置的 `Tinycast Dev`，由 Claude 操作：

| 項目 | 結果 |
|---|---|
| 語言選單（E1） | 通過：只有「English」與「繁體中文」；選繁中並重新啟動後，介面變成繁中 |
| 已儲存 `zh-Hans` 時啟動（E5） | 通過：以英文啟動，儲存的值改寫為 `en`，沒有當機 |
| 表情符號搜尋（E7） | 通過：在繁中介面輸入「貓」與 `cat` 都找得到 🐱 |
| 啟動器、動作選單、選單列選單 | 通過：文字都是繁中 |
| 所有設定頁 | 沒有截字、重疊、殘留簡體或未代入的格式符號。有 4 處譯文不合語境（`Required`、`Joining`、`Fourths`、`Off also skips Tinycast's own prompt.`），已修正，修正後沒有重做實機驗證 |
| 計算機單位換算 | 數值與版面正常；單位名稱是英文，見「已知差異」 |

未檢查：

- 預設關閉的功能（例如 AI 與行事曆）啟用後的畫面，以及停用時打不開的選項選單。
- 歡迎導覽、設定頁的次層畫面與編輯視窗。
- 設定視窗在預設高度下的版面；驗證時把視窗加高，寬度不變。
- E2、E3、E4 與 E6 沒有實機操作，由單元測試驗證。
