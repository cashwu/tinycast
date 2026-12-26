# AGENTS.md

本文件提供 AI coding agent 在這個 Tinycast repository 工作時共用的背景與規則。

這裡是 [abue-ammar/tinycast](https://github.com/abue-ammar/tinycast)（以下稱「上游」）的個人 fork：只加使用者自己要的功能，不送 PR 回上游，並定期把上游的正式版合併進來。使用者日常使用的就是這個 fork 建置的版本。

文件：

- [docs/tdd.md](docs/tdd.md)：TDD 循環、測試隔離規則、驗證指令、完成條件與安裝方式。
- `docs/superpowers/specs/`：fork 各功能的設計，包含不做清單、行為規則、介面變更與驗收範例；其中 `glossary.md` 是術語與對應的程式碼名稱，命名衝突時以它為準。規劃第一個功能時建立。
- `docs/superpowers/plans/`：fork 各功能的 task，包含範圍、依賴、驗收條件與完成狀態。全部完成的移到其中的 `archive/`。
- 上游的參考文件：[architecture.md](docs/architecture.md)（分層、程序與目錄）、[ui.md](docs/ui.md)（設計系統）、[standards.md](docs/standards.md)（Swift 寫法）、[docs/README.md](docs/README.md#features)（各功能的規則）。改到相關部分時才讀對應的段落。

本文件和 tdd.md 與上游文件衝突時，以這兩份為準。上游的 CONTRIBUTING、發版、簽章與 PR 流程不適用。

## 專案概觀

Tinycast 是原生 macOS 選單列啟動器（SwiftUI + AppKit，Swift 6，最低支援 macOS 26），沒有 Dock 圖示，也沒有第三方依賴。用 `Tinycast.xcodeproj` 建置 app；`Package.swift` 定義 `Sources/` 的共用 module，也供編輯器索引與測試使用。

設計文件描述的是目標，不是現況；進度以 task 文件的勾選狀態為準。不要假設還沒實作的元件已經存在，也不要在沒被要求時做超出目前 task 範圍的功能。

## Repository 結構

```text
tinycast/
├── Tinycast/              # app 本體
│   ├── App/               # 啟動流程與 AppCore（組裝共用服務）
│   ├── Features/<功能>/   # 各功能的 model、service、設定與畫面
│   ├── Palette/           # 啟動器面板
│   ├── DesignSystem/      # Theme 與共用元件
│   ├── Platform/          # 跨功能的系統整合
│   ├── Windows/           # 其他視窗
│   └── Resources/         # 翻譯與資料檔
├── Sources/               # app 與 helper 共用的 module
├── Packages/              # 計算機與語法上色，各自有測試
├── Helpers/               # OCR、聽寫與檔案索引的獨立程序
├── Tests/                 # TinycastTests（單元）與 TinycastEndToEndTests（操作桌面）
├── Config/                # xcconfig；Local.xcconfig 是本機簽章設定，不進版控
├── Scripts/               # 產生資料、同步翻譯與上游的發版腳本
├── website/               # 上游的官網，fork 不修改
└── docs/                  # 上游的參考文件，加上這個 fork 的開發文件
```

## 與上游同步

- 新功能優先放在新檔案，對上游既有檔案只做必要的最小修改。不順手重構、改名、搬移檔案或重新排版，也不執行會改寫整個專案的 `Scripts/format.sh`。原因：和上游的差異越大，每次合併的衝突越多。
- 除了本文件，不修改也不刪除上游既有的文件與 `.github/`。fork 改變了上游文件描述的行為時，把差異寫在該功能的設計文件。原因：這些檔案上游常更新，改了每次同步都要解衝突。
- 只在使用者要求時同步，對象是上游最新的正式版 tag（`vX.Y.Z`），不是上游的 `main` 或 beta。原因：正式版比較穩定，合併次數也比較少。上游的 remote 名稱是 `upstream`（`https://github.com/abue-ammar/tinycast.git`），不存在時先取得使用者同意再加入。
- 以 `git merge --no-ff --no-commit <tag>` 合併，執行 tdd.md 的完整驗證並回報後，再取得同意 commit。合併獨立成一個 commit，不和功能修改混在一起，也不改寫已 push 的歷史，這樣出問題時能分清是上游還是自己的修改。
- 本文件和上游衝突時保留 fork 的版本，再看上游這次改了什麼；影響程式正確性的新規則補進「不可違反的設計約束」。
- 保持自動更新停用（`AppCore` 建立 `UpdateCheckStore` 時指定 `.development`），不改更新功能的其他程式碼；介面上的更新入口依 `updatesItself` 隱藏，並從設定搜尋移除。原因：更新來源是上游的正式版，安裝後會蓋掉這個 fork 的功能；要更新就合併上游後重新建置。
- 保持 iCloud 同步停用：沒有 iCloud 權限的建置會在啟動時關閉開關（`CloudSyncAvailability.keepsSyncOn`），`SettingsSection.tabs` 與設定搜尋的 `entries` 不列出 iCloud Sync 頁。`Features/CloudSync/` 與各功能的 `SyncSource` 保留不刪。原因：本機憑證拿不到 iCloud 權限；這些程式碼上游常改，刪掉後每次合併都會衝突。
- 保持 Raycast 匯出檔（`.rayconfig`）的匯入入口隱藏：備份頁的區段（`BackupSettingsView.offersRaycastImport`）、設定搜尋的項目、啟動器的指令（`AppIndex.hiddenCommands` 的初始值）與歡迎導覽的匯入頁（`OnboardingModel.Step.allCases`）。匯入的程式碼保留不刪；指令頁的「Import Raycast Scripts」是另一個功能，不隱藏。原因：使用者不需要這些入口，保留程式碼可以減少合併衝突。
- 保持備份頁的兩個上游區段隱藏：Not Included（`BackupSettingsView.offersExclusions`）不顯示；Settings File 只在 `settings.json` 鏡像仍開著時顯示（`offersSettingsFile`），讓使用者能關閉它。兩者都不列入設定搜尋的 `entries`，程式碼保留不刪。原因：偏好設定改由資料夾同步（[設計](docs/superpowers/specs/2026-12-26-folder-sync-settings.md)），同一份設定不能有兩套同步；保留程式碼可以減少合併衝突。
- 保持筆記與文字片段選擇資料夾的入口隱藏（`NotesSettingsView.offersFolder`、`SnippetsSettingsView.offersFolderChoice`），設定搜尋也不列出，程式碼保留不刪；`notes.folder` 與 `snippets.folder` 不透過資料夾同步。原因：選了同步資料夾時，兩者固定放在其中（[設計](docs/superpowers/specs/2026-12-26-content-in-sync-folder.md)）；保留程式碼可以減少合併衝突。
- 介面只保留英文與繁體中文（[設計](docs/superpowers/specs/2026-12-26-languages.md)）。合併上游時移除其他語系的翻譯與表情符號關鍵字，並依設計文件的術語補齊新增字串的繁中。原因：使用者只需要這兩種語言；上游沒有繁中，新字串不補就會夾雜英文。
- 衝突牽涉行為取捨時，說明兩邊的差異並由使用者決定。

## 開發流程

- 依 [tdd.md](docs/tdd.md) 的 Red／Green／Refactor 開發，修 bug 前先寫能重現問題的測試。原因：先看到測試以預期原因失敗，才能確認它真的驗到新行為。
- 會開啟視窗、搶走鍵盤焦點或改動系統狀態的操作（啟動 app、end-to-end 測試、實機驗證、安裝），執行前先說明要跑什麼、大約多久，取得使用者同意才開始。每次執行都要重新問，等使用者回覆後才開始：先前的同意只涵蓋那一次，修正後重做同樣的檢查也要再問，只發通知不算取得同意。原因：執行期間會打斷使用者手上的工作，使用者的點擊或按鍵也可能落到測試視窗上，讓結果作廢。單元測試不顯示視窗，不需要先問。
- 每個 task 完成實作與檢查後，交給 sub-agent review，修正成立的問題。原因：實作的人容易漏看自己的假設。只改動回報指出的句子時不必重審，動到行為或介面時重審。
- 目前 task 範圍內、不需要使用者決定的步驟直接繼續。引入第三方套件、修改「不可違反的設計約束」、commit、push，或需求牴觸該約束時，先問使用者。

## 不可違反的設計約束

- **狀態有唯一的擁有者**：`AppCore` 組裝共用服務，功能的狀態由該功能的 coordinator、store 或 session 持有，操作經由 coordinator。不另建 singleton。
- **程序權限**：只有 Tinycast 自己的程式碼能以 `ProcessRole` 執行，因為它持有隱私授權、鑰匙圈與偏好設定；其他程序只和主程式溝通。
- **設定視窗是另一個程序**：設定視窗在 `UserDefaults` 以外寫入的 store 需要 `SharedDomain`，否則主程式會用舊資料蓋掉新資料（architecture.md 的 Processes）。
- **Model 保持純粹**：`Model/`、`Sources/`、package，以及 `.swiftlint.yml` 的 `model_purity` 列出的檔案不 import AppKit、SwiftUI、Cocoa；時鐘、匯率等環境輸入用注入的，這樣才能獨立測試。
- **嚴格並行檢查**：遵守 Swift 6 strict concurrency，不為了通過編譯關閉檢查。耗時工作離開 main actor；每個 task 要有擁有者並處理取消，`await` 之後重新確認狀態是否還有效。
- **保護使用者資料**：fork 的安裝版和官方版共用 bundle ID、設定與資料，升級時不能遺失。持久化資料依 `Bundle.main.bundleIdentifier` 分開，讓開發用的 `Tinycast Dev` 碰不到日常資料。需要資料遷移時先說明做法，並把移除條件記在該功能的設計文件。
- **設定項目**：新增偏好設定時，分別決定要不要進備份與 `settings.json`；加入 `settings.json` 的設定也會透過資料夾同步到其他 Mac，各台不同的位置要在 `SettingsFolderSyncSource` 排除。備份與 `settings.json` 都不能用來授予權限，使用者內容和這台電腦專屬的狀態不寫進 `settings.json`（[backup.md](docs/features/backup.md)、[settings-file.md](docs/features/settings-file.md)）。
- **網路**：使用私有的 `.ephemeral` session 並設 `urlCache = nil`，不用 `URLSession.shared`。
- **介面**：設計數值用 `Theme.swift`。詢問用 `DialogController`，回報用 `HUDPresenter`，設定頁用 SwiftUI 的 `confirmationDialog` 或 `alert`；不用 `NSAlert`。不修改 `DesignSystem/Scrolling/` 的 `EdgeDissolve.swift` 與 `ThinScrollbar.swift`。
- **啟動器分類**：區段與顯示分類依 `AppEntry.Kind`，不從 entry ID 推斷。
- **介面文字要有翻譯**：新增的介面文字補齊 app 已支援的所有語言，避免其他語言的介面夾雜英文。
- **兩份建置設定保持同步**：修改 target、resource 或依賴時，`Tinycast.xcodeproj` 與 `Package.swift` 一起改，否則 app 建置或 SwiftPM 測試會壞掉。
- **產生的檔案不手改**：`*.generated.swift` 與 `Resources/EmojiKeywords/` 由 `Scripts/` 的腳本產生（[development.md](docs/development.md#generated-data)）。

需求和上述約束衝突時，先停下來問使用者，不要自行放寬。

## 文件同步

行為變更要在同一次修改中同步文件：

- 規則、介面或驗收範例改變 → 更新該功能的設計文件。
- task 範圍、依賴或狀態改變 → 更新該功能的 task 文件。
- 新增或改名的概念 → 更新 glossary.md。
- 驗證指令、測試規則或安裝方式改變 → 更新 tdd.md。
- 頂層目錄改變 → 更新本文件的「Repository 結構」。
- 給使用者自己執行的指令用 fish 語法。

## 收尾回報

task 收尾依序使用以下標題，沒有內容時寫「無」：

1. **需要你決定**：例如是否 commit、push，並附上建議的 commit message；以及需要使用者配合的實機驗證。
2. **變更**：修改內容與同步的文件。
3. **檢查結果**：sub-agent review，以及 tdd.md 完成條件各項的實際結果。
4. **未執行或未同步**：略過的檢查、沒做的實機驗證與沒同步的文件。

## Commit 慣例

Conventional Commits，描述用繁體中文，不加 AI 署名。scope 用功能名稱，例如 `launcher`、`clipboard`、`notes`；只改文件時用 `docs`，不帶 scope。

```text
feat(clipboard): 剪貼簿歷史加入來源 app 篩選
test(notes): 補齊筆記資料夾遺失時的案例
docs: 建立 tdd.md 與 AGENTS.md
```

- 直接在 `main` 開發，開分支前先問使用者。
- 每次 commit 前都要先取得使用者同意。task 完成後保留修改，附上建議的 commit message 等使用者決定。
- 每個 task 獨立 commit，不混入不屬於該 task 的修改。
- 每次 `git push` 前都要另外取得使用者同意。原因：GitHub 上的這個 repo 是公開的。

## 維護本文件

本文件每個 session 都會完整載入，只放跨 task 穩定、而且無法從程式碼或其他文件直接取得的資訊。規格放設計文件，任務放 task 文件，測試細節放 tdd.md，這裡只用連結指過去。新增規則時附上原因，寫成現行規則，不寫修改歷史、task 編號或驗證證據。

## 語言

文件、commit message 與對使用者的回覆使用繁體中文。程式碼註解使用英文，和上游既有程式碼一致；註解只說明程式碼無法表達的原因、限制與邊界。程式碼識別字和技術名詞維持英文。
