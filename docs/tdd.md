# Tinycast：TDD 與驗證

> 測試的寫法與隔離工具見上游的 [testing.md](testing.md)，這裡只寫這個 fork 的要求和常用指令。

## 1. 適用範圍

- 決定行為的程式碼依本文件的 TDD 循環開發：`Model/`、store、coordinator、session，以及 `Packages/` 與 `Sources/` 的邏輯。
- 純視覺排版不強制 TDD，改以實機檢查，並遵守 [ui.md](ui.md)。
- 系統權限、全域快捷鍵、真實的視窗操作等自動測試到不了的行為，以 §5 的實機驗證為準。
- 問題只能在實機重現時，先記下重現步驟，修完照同樣步驟確認。

## 2. 開發循環

1. **Red**：先寫描述預期行為的測試，實際執行並確認它因為還沒實作而失敗。型別還沒定義、無法編譯時，先補最小的空殼，讓測試能編譯但斷言失敗。
2. **Green**：只寫足以通過測試的最小實作。
3. **Refactor**：測試保持通過，只整理這次新增或修改的程式碼。

每個循環只處理一個小而明確的行為。測試名稱要寫出情境和預期結果。

## 3. 測試規則

- 用 Swift Testing，寫法見 testing.md 的 [Writing a suite](testing.md#writing-a-suite)。fork 功能的測試放在新檔案。
- 設定、檔案、剪貼簿與 Keychain 一律隔離，做法見 [Isolation](testing.md#isolation)。原因：測試由 `Tinycast Dev.app` 執行，沒有隔離時會碰到它的真實資料。
- 時鐘、網路回應和系統操作用注入的方式替換，不依賴外部網路或測試順序。
- 非同步與檔案流程要涵蓋成功、失敗，以及進行中被取消的情況。
- 設計文件的驗收範例要有對應測試，測試名稱或註解標出編號，例如 `E2`。
- 不能用刪除、略過或放寬有效斷言的方式讓實作通過。

## 4. 驗證指令

在專案根目錄執行（fish 也能直接用）。

### 簽章設定

使用本機的 Apple Development 憑證。`Config/Local.xcconfig` 不進版控，Debug 建置會自動讀取；換電腦時重新建立，內容如下，`DEVELOPMENT_TEAM` 填憑證所屬的 Team ID：

```text
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = <Team ID>
```

不使用上游的 `Tinycast Self-Signed` 憑證，也不需要 SwiftLint。

### 測試

開發中只跑相關的測試，把 `PaletteSuite` 換成對應名稱：

```sh
xcodebuild test -project Tinycast.xcodeproj -scheme Tinycast -destination "platform=macOS,arch=arm64" -derivedDataPath build/DerivedData -parallel-testing-enabled NO -quiet -only-testing:TinycastTests/PaletteSuite
```

修改告一段落後跑完整驗證，約 7 分鐘。測試同時會建置 Debug app：

```sh
xcodebuild test -project Tinycast.xcodeproj -scheme Tinycast -destination "platform=macOS,arch=arm64" -derivedDataPath build/DerivedData -parallel-testing-enabled NO -quiet
node Scripts/check-settings-search.js
node Scripts/check-localizations.js
git grep -nE 'import (AppKit|SwiftUI|Cocoa)$' -- 'Tinycast/**/Model/**' 'Packages/*/Sources/**' 'Sources/**'
git diff --check
```

- `git grep` 應該沒有輸出；有輸出表示 model 引入了介面 framework。

- 兩個 Node 腳本檢查設定搜尋的索引與缺少的翻譯。原因：這兩種遺漏都能通過編譯，執行時才會出現。
- `git diff --check` 不檢查未追蹤的檔案，有新檔案時先執行 `git add -N <檔案>`。
- 介面文字有變動時，先執行一次 `./Scripts/sync-strings.sh` 並補齊翻譯，再跑完整驗證。
- end-to-end 測試（`TinycastEndToEnd` scheme）會操作桌面並搶走焦點，不屬於平常的完整驗證。改到它涵蓋的流程時才跑，執行前先取得使用者同意，做法見 [End-to-end UI tests](testing.md#end-to-end-ui-tests)。
- 上游沒有執行測試的 CI，所以同步上游後也要在本機跑完整驗證，並確認 `AppCore` 建立 `UpdateCheckStore` 時仍指定 `.development`。原因：測試在 `Tinycast Dev` 內執行，它本來就不會更新，所以測試抓不到這項設定被合併蓋掉。
- 同步上游後還要確認 `CloudSyncCoordinator.start()` 仍呼叫 `CloudSyncAvailability.keepsSyncOn`，而且上游新增的設定頁都列在 `SettingsSection.tabs`。原因：啟動時的接線沒有測試；`SettingsTab.allCases` 由 `tabs` 推導，漏列的頁不會讓測試失敗。
- 完整測試出現失敗時，先在沒有修改的版本重跑同一組，分清是原本就有的失敗還是這次造成的，並在回報中列出。

## 5. 需要使用者配合的驗證

步驟、執行的人與結果（日期、環境、觀察到的現象）記在該功能的 task 文件。需要檢查的項目可參考 testing.md 的 [Manual regression sweep](testing.md#manual-regression-sweep)。

- 每次執行前都先說明範圍、大約多久和需要使用者做的事，等使用者同意後才開始；重做同樣的檢查也要再問一次，不沿用先前的同意。
- 開發中用 Debug 建置的 `Tinycast Dev.app` 驗證。它的設定和資料與日常版本分開，但共用鍵盤：不要在兩邊設定同一個快捷鍵，Hyper Key 也只在其中一邊開啟。
- 沒有執行的項目在收尾時列在「未執行或未同步」，不能寫成通過。

## 6. 完成條件

一項修改至少符合以下條件才算完成：

- §1 適用 TDD 的行為有測試，而且這些測試先以預期原因失敗過；其他行為依 §5 驗證。
- §4 的完整驗證通過，沒有新增編譯警告或新的測試失敗。只改文件時，只檢查連結、文件中的指令與 `git diff --check`。
- 對應的驗收範例已有測試或實機驗證結果；還沒驗證的項目明確列出。
- 新增或修改的測試沒有讀寫使用者的設定、資料或剪貼簿。
- sub-agent review 成立的問題都已修正。
- 設計、task 與術語文件已同步。

## 7. 建置與安裝日常版本

日常版本是 Release 建置的 `Tinycast.app`，和官方版共用 bundle ID、設定與資料。

| 項目 | 格式 | 範例 |
|---|---|---|
| 版本號 | 已合併的最新上游正式版 | `0.23.0` |
| build 號 | `<上游 build 號>.<建置日期>` | `160.20261224` |
| git tag | `cash-<版本號>-<建置日期>` | `cash-0.23.0-20261224` |

同一天的第二版起，build 號與 tag 都在最後加上 `.2`、`.3`，例如 `160.20261224.2`。設定的「關於」頁會顯示 `Version 0.23.0 (160.20261224)`，看到日期就是 fork 的版本；官方版只有 `160`。

上游 build 號是該版本正式版發布流程的執行編號。

建置（fish）。同一天的第二版起，把 `set suffix` 改成 `.2`、`.3`：

```fish
set app_version (git tag --merged HEAD | string match -rg '^v(\d+\.\d+\.\d+)$' | sort -V | tail -1)
set upstream_build (gh run list -R abue-ammar/tinycast -w release.yml -L 100 --json number,displayTitle,conclusion -q ".[] | select(.conclusion == \"success\" and (.displayTitle | startswith(\"Tinycast $app_version · stable\"))) | .number" | head -1)
set suffix ''
if string match -rq '^\d+$' -- "$upstream_build"
    xcodebuild clean -project Tinycast.xcodeproj -scheme Tinycast -configuration Release -destination "platform=macOS,arch=arm64" -derivedDataPath build/Release -quiet
    and xcodebuild build -project Tinycast.xcodeproj -scheme Tinycast -configuration Release -destination "platform=macOS,arch=arm64" -derivedDataPath build/Release -xcconfig Config/Local.xcconfig MARKETING_VERSION=$app_version CURRENT_PROJECT_VERSION=$upstream_build.(date +%Y%m%d)$suffix -quiet
    and codesign --verify --deep --strict build/Release/Build/Products/Release/Tinycast.app
else
    echo '查不到上游 build 號，沒有建置'
end
```

- 建置前先 clean，它只刪除 `build/Release` 中的建置產物，不影響其他檔案。原因：增量建置不會刪除已移除語系的 `.lproj` 與表情符號關鍵字，它們會跟著裝進日常版本。
- 版本號以參數傳入，不寫進專案檔。原因：專案檔的版本固定是 `0.1.0`，改了會增加合併衝突。
- 從已 commit、沒有未提交修改的狀態建置，安裝後在該 commit 打附註 tag（`git tag -a`）。原因：tag 要能對應到實際安裝的程式碼。
- tag 不用 `v` 開頭。原因：`vX.Y.Z` 保留給上游，同步和每日檢查都靠它判斷版本。push tag 和 `git push` 一樣，要先取得使用者同意。
- 安裝前取得使用者同意，由使用者結束 Tinycast。把 `/Applications/Tinycast.app`、`~/Library/Application Support/com.abueammar.tinycast` 與 `~/Library/Preferences/com.abueammar.tinycast.plist` 備份到 `~/tinycast-backup-<日期>`，舊版 app 不直接刪除。
- 備份還要包含設定中自訂的筆記與 snippets 資料夾（`defaults read com.abueammar.tinycast` 的 `notesFolder`、`snippetsFolder`）。
- `settings.json` 鏡像仍開著時（`defaults read com.abueammar.tinycast settingsFileEnabled` 是 `1`），也要備份 `~/.config/tinycast` 的內容。它可能是指向同步資料夾的 symlink，要複製目標中的檔案，不能只複製連結。選了同步資料夾的 Mac 會關閉鏡像，檔案不再更新，偏好設定以上面的 plist 為準；更新到這個行為之前與移除該資料夾之前，仍要備份一次。
- 鑰匙圈中的 API key 不在備份內，讀不到時要重新輸入。
- 首次安裝前確認 Homebrew 沒有管理 Tinycast（`brew list --cask`）。原因：`brew upgrade` 可能用官方版蓋掉 fork。要移除時由使用者決定，在備份之後、安裝之前執行，不加 `--zap`。
- iCloud 同步在這個 fork 不能用，設定頁已隱藏，之前開著的開關會在啟動時關閉。原因：它需要上游作者帳號簽發的描述檔，本機憑證拿不到。
- 從官方版換過來時簽章不同，macOS 會要求重新授權輔助使用等權限，也可能詢問是否允許存取鑰匙圈。
