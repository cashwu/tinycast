# 以資料夾同步取代 iCloud 同步：task 文件

目標：fork 沒有 iCloud 同步可用，改把要同步的內容放在使用者選的資料夾，由 Synology Drive 之類的工具在三台以上的 Mac 之間同步。所有 Mac 都裝 fork。

設計見 [設計文件](../../specs/2026-12-24-folder-sync.md)，行為規則以 `R<n>`、驗收範例以 `E<n>` 引用；術語見 [glossary.md](../../specs/glossary.md)。各 task 完成時要符合[完成條件](../../../tdd.md#6-完成條件)。

## 現況

| 內容 | 目前的存放方式 | 處理方式 |
|---|---|---|
| 筆記、snippets | 每項一個檔案，資料夾可在設定中選擇 | 已放在 Synology Drive，不用做 |
| 偏好設定、app 與指令的快捷鍵和別名、視窗版面、聽寫設定 | `~/.config/tinycast/settings.json`，原本由 Syncthing 同步 | T2 改放 Synology Drive |
| 快速連結 | `quicklinks.sqlite3` | 資料夾同步 |
| AI 指令、自訂 quick action | `chat-presets.json`、`quick-actions.json`，路徑固定 | 資料夾同步 |
| 我的最愛、fallback 順序 | `UserDefaults`，不在 `settings.json` 內 | 資料夾同步 |
| 快速連結、quick action 的快捷鍵和別名 | `UserDefaults`，不在 `settings.json` 內 | 資料夾同步 |
| snippets、Apple 捷徑、extension 指令的快捷鍵和別名 | `UserDefaults`，不在 `settings.json` 內 | 不同步，原因見設計文件的「不做」 |
| MCP server 清單、AI 對話紀錄、剪貼簿歷史 | 偏好設定與資料庫 | 使用者決定不同步 |
| 鑰匙圈中的 API key 與憑證 | 鑰匙圈 | 不同步，維持現狀 |

## Task

- [x] **T1** 決定範圍與做法，寫出設計文件
  - 狀態：已完成，使用者於 2026-12-25 同意設計文件；必要
  - 範圍：
    - [x] 和使用者確認同步內容、Mac 數量、`settings.json` 的同步工具，以及修改遇到刪除時的處理
    - [x] 查清我的最愛等內容的存放方式，以及 `SyncSource` 能否脫離 CloudKit 使用
    - [x] 寫設計文件與術語表，補上後續 task
  - 依賴：無
  - 驗收：使用者同意設計文件，每條行為規則都有驗收範例，包含兩台 Mac 同時修改、刪除、離線後重新連線，以及資料夾消失

- [x] **T2** 把 `settings.json` 改放同步資料夾
  - 狀態：已完成，使用者於 2026-12-25 確認驗收；必要，不需要改程式
  - 範圍：
    - [x] 使用者確認每台 Mac 都已移除 Syncthing 的這個資料夾，以及 chezmoi 管理的 `.config/tinycast/.stignore`。原因：同一個檔案不能有兩套同步工具。2026-12-24 查過的這台已經沒有 Syncthing 的檔案，chezmoi 也不再管理
    - [x] 使用者結束 Tinycast。Claude 備份後，把 `settings.json` 搬到 `~/SynologyDrive/Tinycast/config/`，再讓 `~/.config/tinycast` 成為指向該資料夾的 symlink
    - [x] 其他 Mac 逐台處理：先確認 Synology Drive 已下載 `config/settings.json`，結束 Tinycast，備份原資料夾，再建立同樣的 symlink
  - 做法的理由：連結整個資料夾，不連結單一檔案。實測檔案的 symlink 在目標消失時，app 下次存檔會把它換成一般檔案，同步就無聲中斷；資料夾的 symlink 只會寫入失敗，連結仍在
  - 依賴：無
  - 驗收（實機）：在 app 改一項設定後，同步資料夾的檔案跟著更新；直接修改同步資料夾的檔案後，app 與另一台 Mac 都會套用；暫時把 `config` 改名並改一項設定，再改回來，symlink 仍存在，之後的設定照常同步
  - 實機結果（2026-12-25，M2 Max 與 M5，版本 `160.20261225`，由使用者操作）：兩台都已連結，雙向修改設定都會套用，`config/settings.json` 有更新，symlink 仍在。使用者決定不做 `config` 暫時改名後恢復的檢查

- [x] **T3** 戳記、檔案格式與合併規則
  - 狀態：已完成；必要
  - 範圍：
    - [x] `FolderSyncStamp`：戳記的順序與操作的時間
    - [x] `FolderSyncDocument`：讀寫檔案內容，從多個檔案選出每項的勝出版本，並處理同一個項目的不同副本；判斷副本的條件由外部傳入
  - 介面變更：只有新增，放在 `Features/FolderSync/Model/`
  - 依賴：T1
  - 驗收：R1、R2、R6 的合併，以及 R12 對檔案內容的判斷；E2～E4、E10、E31～E33 的合併結果，E22、E24、E45 的解析，且檔案順序不影響結果
  - 驗證層級：單元測試

- [x] **T4** 同步 session 與本機狀態
  - 狀態：已完成；必要
  - 範圍：
    - [x] `FolderSyncStateStore`：本機狀態與硬體識別碼
    - [x] `FolderSyncFolder`：讀寫同步資料夾，監看留給 T5
    - [x] `FolderSyncSource`：包裝沿用的上游來源，並提供 R6 的實際判斷條件
    - [x] `AliasSyncSource`、`HotKeySyncSource`：別名、快捷鍵與衝突
    - [x] `FolderSyncSession`：加入、記錄本機變更、合併、套用、發布與暫停。恢復加入前被刪除的項目時沿用刪除記號的種類，而且只恢復一次（R7、E50）
  - 介面變更：只有新增，放在 `Features/FolderSync/Service/`；`QuicklinkSyncSource.sameName` 改為同模組可用；`HotKeyManager` 新增 `conflictingAction(with:for:excluding:)`，`conflictOwner` 改呼叫它，行為不變
  - 依賴：T3
  - 驗收：R1～R14、R16～R21；E1～E17、E19、E21～E26、E28、E29、E31～E50。快捷鍵衝突的 HUD 與列表由 T5、T6 負責
  - 驗證層級：整合測試。測試中建立三台 Mac，各有獨立的真實 store、來源與本機狀態，共用一個真實的暫存資料夾；以延後複製檔案模擬離線與下載到一半，不使用假的來源。快捷鍵使用真實的 `HotKeyManager`，不向系統註冊

- [x] **T5** 接上 app：生命週期、時機與設定值
  - 狀態：已完成；必要
  - 範圍：
    - [x] 新增 `folderSyncFolder` 偏好設定，不進備份與 `settings.json`
    - [x] `FolderSyncFolder` 監看資料夾，消失後再出現時重新監看
    - [x] `FolderSyncCoordinator`：同步的時機、停用與更換資料夾，衝突第一次出現時以 `HUDPresenter` 提示；來源由 `AppCore` 建立；在 `AppCore` 接線，包含正常結束時的通知
  - 介面變更：設計文件「模組與介面變更」中的 `AppSettingsKey`、`AppSettings`、`SettingsBackupCoverage`、`AppCore`
  - 依賴：T4
  - 驗收：R9、R11、R15、R17 的 HUD、R20、R22；E17、E18、E20、E27、E30、E42、E47
  - 驗證層級：整合測試，使用真實的監看與暫存資料夾；`AppCore` 的接線由 T7 實機驗證

- [x] **T6** 設定頁的 Folder Sync 區段
  - 狀態：已完成；必要
  - 範圍：
    - [x] `MainAppStatus` 加入狀態並由 `SettingsProcessController` 填入，備份頁加入區段與設定搜尋項目
    - [x] 補齊所有語言的翻譯
  - 介面變更：設計文件「模組與介面變更」中的 `MainAppStatus`、`SettingsProcessController`、`BackupSettingsView`、`SettingsAnchor`、`SettingsSearchCatalog`
  - 依賴：T5
  - 驗收：設計文件「介面」一節；E8、E24、E43、E46 的提示與列表，以及選到不能寫入的資料夾；兩個 Node 檢查腳本通過
  - 驗證層級：單元測試（狀態與搜尋）；實機檢查畫面，並確認 coordinator 的狀態會傳到設定視窗
  - 實機結果（2026-12-25，macOS 27.3，Debug 建置的 Tinycast Dev，由 Claude 操作）：選擇資料夾、拒絕不能讀寫的資料夾、已同步、資料夾找不到後恢復、無法寫入後恢復、有較新的 Mac、快捷鍵衝突列表、更換資料夾與停止同步，狀態都會傳到設定視窗，顯示符合設計文件；設定搜尋找得到這個區段，德文版面沒有截斷

- [x] **T7** 多台 Mac 實機驗收
  - 狀態：已完成，使用者於 2026-12-25 確認驗收，並決定只以兩台驗收；必要，需要使用者配合
  - 範圍：
    - [x] 每台 Mac 先依 [tdd.md](../../../tdd.md#7-建置與安裝日常版本) §7 備份應用程式資料與偏好設定，再安裝同一版並選擇同一個同步資料夾
    - [x] 以 Synology Drive 傳送，驗證加入、新增與修改。原訂的 E2、E5、E6、E8、E11、E12、E20、E26、E37、E46 由整合測試驗證，使用者決定不做實機驗證
  - 依賴：T5、T6
  - 驗收（實機）：兩台的結果一致，同步資料夾中沒有衝突檔
  - 實機結果（2026-12-25，M2 Max 與 M5，版本 `160.20261225`，由使用者操作）：M2 先加入、M5 後加入，兩個檔案的項目與戳記完全一致，沒有衝突檔；在一台新增、在另一台改名的快速連結，兩邊都會更新
