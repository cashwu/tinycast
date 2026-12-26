# 偏好設定併入資料夾同步：task 文件

目標：選好同步資料夾後，偏好設定跟著同步，不再需要 `settings.json` 鏡像與 symlink。

設計見 [設計文件](../../specs/2026-12-26-folder-sync-settings.md)，規則以 `R<n>`、驗收範例以 `E<n>` 引用；R1～R22、E1～E50 在 [原設計](../../specs/2026-12-24-folder-sync.md)。術語見 [glossary.md](../../specs/glossary.md)。各 task 完成時要符合[完成條件](../../../tdd.md#6-完成條件)。

順序是 T1 → T2 → T3 → T4。T1～T3 都完成前不安裝日常版本。

- [x] **T1** 同步來源與合併規則
  - 狀態：已完成（2026-12-26）；必要
  - 範圍：
    - [x] `SettingsFolderSyncSource`、`HiddenItemsSyncSource` 與兩個新的 `FolderSyncSourceID`
    - [x] `FolderSyncOwners`、`HotKeySyncSource`、`AliasSyncSource` 擴大範圍（R28、R30），包含 `HotKeyManager` 的共用比較
    - [x] `FolderSyncSource`、`FolderSyncSession`、`FolderSyncStateStore`、`FolderSyncCoordinator`：第一次讀到的項目（R25）、升級後的第一次記錄（R27）、重新出現與自動清除（R28）
    - [x] 測試用的 `FolderSyncMac` 可加入新來源，並能替換 app 的位置（使用真實的暫存檔案）與認得的 key；`isAIEnabled` 改讀 `settings.aiEnabled`。包裝來源的測試類別要轉交新成員，否則會用到預設值。E71 的兩台都要在設定改變時呼叫 `retargetHyperBindings`，E73 要在觀察到 `dictationMode` 改變後才套用到 `dictationHoldToTalk`，和 `AppCore` 的順序相同，並同步到不再改變後才檢查。升級的案例以舊版格式的狀態檔開始
    - [x] 調整設計文件列出的既有測試，並同步原設計的 E8
  - 範圍界線：不接到 `AppCore`，app 的行為還不改變
  - 介面變更：設計文件表格中 `FolderSyncSourceID` 到 `HotKeyManager` 的各列。`appWasRemoved` 由測試直接呼叫，T2 才接上。`AppCore+FolderSync.swift` 先讓 `FolderSyncOwners` 關閉所有新範圍，包含內建指令、系統動作、啟動器與聽寫，由 T2 開啟；新範圍關閉時，不標記「已用新範圍記錄過」
  - 依賴：無
  - 驗收：R23～R30；E51～E64、E67～E71、E73～E82，包含衝突的 HUD 與列表。E51 只看設定值，套用後的畫面由 T4 檢查
  - 驗證層級：整合測試，新增案例。沿用多台 Mac 共用真實暫存資料夾的做法，使用真實的 store 與 `SettingsFileSchema` 的 bindings；正向至少 E51、E58，負向至少 E60、E62、E78、E80

- [x] **T2** 接上 app，並停用鏡像
  - 狀態：已完成（2026-12-26）；必要。端對端測試在 M2 執行，6 個案例全部通過。沒有執行過的三處併入 T3 的實機檢查
  - 範圍：
    - [x] `AppCore+FolderSync.swift` 建立來源、開啟新範圍，傳入 app 的位置與視窗管理的 store
    - [x] 依 R31 關閉鏡像、丟棄等待清單
    - [x] `AppCore` 掃描後與 `UninstallCoordinator` 解除安裝後呼叫 `appWasRemoved`（R28）
    - [x] 端對端測試的 `EndToEnd.run` 加入「儲存的偏好設定」參數，在 `resetPreferences()` 之後、啟動之前寫入
    - [x] 同步原設計：同步內容表、「不做」的偏好設定、R8、R17、R19 的順序與 E30
  - 介面變更：設計文件表格中的 `AppCore+FolderSync.swift`、`AppCore`、`UninstallCoordinator`、`LauncherSettingsFile`
  - 依賴：T1
  - 驗收：R31；E65、E66 的鏡像部分、E72；掃描與解除安裝這兩處的清除，都會通知 `FolderSyncCoordinator`
  - 驗證層級：端對端測試，在 `SettingsTests` 旁新增案例：正向是選好資料夾後改變設定，同步資料夾的檔案出現該設定，並在關閉「系統設定」類別時檢查面板的別名仍會同步；設定在 app 結束期間寫入偏好設定，因為設定視窗是另一個程序，測試不操作它；負向是 E65，同時檢查設定值與 `settings.json` 的 bytes，並先確認同步資料夾中出現檔案，否則偏好設定沒被讀到時也會通過。執行前先取得使用者同意。E65 用儲存的偏好設定，不用啟動參數，因為啟動參數會一直蓋過儲存的值。E72 用整合測試，以真實的 `LauncherSettingsFile` 驗證。`removeAppBindings` 回傳清除的 app 用單元測試；兩處通知若無法自動測試，由 review 逐一確認並寫入回報

- [x] **T3** 整理備份頁
  - 狀態：已完成（2026-12-26）；必要。「第一次 app 掃描完成前停止同步」經 review 驗收，未實機驗證（使用者同意）
  - 範圍：
    - [x] 隱藏 Not Included，Settings File 只在鏡像開著時顯示，調整區段順序，更新 Folder Sync 的說明
    - [x] 更新設定搜尋與繁體中文翻譯
    - [x] 更新 `AGENTS.md`：說明隱藏的入口與原因；「設定項目」的約束補上「加入 `settings.json` 的設定也會同步到其他 Mac」。修改約束前先取得使用者同意
    - [x] 更新 `tdd.md` §7 對 `~/.config/tinycast` 的備份說明
    - [x] 檢查 T2 中只經過 review、沒有執行過的三處：
      - [x] 執行中才選資料夾：鏡像關閉，`settings.json` 之後不再改變。通過
      - [x] 第一次 app 掃描完成前停止同步：鏡像不會重新啟動，`settings.json` 沒有被套用。經 review 驗收，未實機驗證（使用者同意）
      - [x] 兩處 `appWasRemoved`：掃描發現 app 已移除，以及用 Tinycast 解除安裝 app 後，同步資料夾中該 app 的項目都沒有變成刪除記號。通過
    - [x] 修正設計文件「待驗證」一節記錄的殘留，並補上測試（E83）
    - [x] 重做解除安裝的實機檢查：這台沒有殘留，同步資料夾中沒有因此產生刪除記號，裝回後恢復
  - 實機檢查：2026-12-26，M2，macOS 27.3，Debug 建置的 `Tinycast Dev`，使用暫存的家目錄與同步資料夾，由 Claude 操作
    - 備份頁：繁中與英文的排版、區段順序、搜尋（兩個找不到、兩個找得到）、關閉鏡像後區段消失，都通過
    - E63：不重新啟動與重新啟動後裝回，別名與快捷鍵都恢復，發布的項目不變。通過
    - E75：對其他 Mac 發布的別名、快捷鍵與隱藏狀態都不變，但這台有殘留。修正後重做，連續 5 次解除安裝都通過，其中 2 次包含隱藏狀態、2 次在解除安裝後重新啟動
  - 介面變更：設計文件表格中的 `BackupSettingsView`、`SettingsSearchCatalog`、`FolderSyncSection`
  - 依賴：T2。原因：說明文字要在功能真的可用之後才改
  - 驗收：設計文件「介面」一節、E66 的區段顯示、E83 與「待驗證」一節；搜尋找不到兩個隱藏的區段，找得到 Folder Sync；兩個 Node 檢查腳本通過
  - 驗證層級：單元測試（設定搜尋）與整合測試（E83），新增案例；實機檢查 `Tinycast Dev` 的備份頁、解除安裝 app 與上述三處中的兩處，執行前先取得使用者同意

- [x] **T4** 兩台 Mac 實機驗收
  - 狀態：完成（2026-12-26）；必要，需要使用者配合
  - 範圍：
    - [x] 依設計文件「升級步驟」確認設定一致，並依 [tdd.md](../../../tdd.md#7-建置與安裝日常版本) §7 備份
    - [x] 使用者連續更新兩台 Mac，並操作驗收項目
    - [x] 驗收後，Claude 取得同意後在兩台移除 symlink，並在備份後移除同步資料夾中的 `config/`
  - 介面變更：無
  - 依賴：T3
  - 驗收（實機）：E51 的外觀與一個 app 快捷鍵雙向同步；兩台更新後設定沒有遺失；兩台的鏡像都已關閉，`config/settings.json` 不再更新；同步資料夾中沒有衝突檔；移除 symlink 與 `config/` 後仍正常同步
  - 驗證層級：實機，由使用者執行
  - 結果（M2 Max 先更新，M5 Max 接著更新，版本 `0.23.0 (160.20261226.2)`）：
    - 更新前後比對整份偏好設定，沒有遺失；兩台的鏡像都已關閉，`config/settings.json` 沒有再被改寫
    - M5 改外觀、M2 設定 app 快捷鍵，另一台都跟著變；在 M5 改回外觀並清除快捷鍵，也同步到 M2。兩台的同步檔案內容相同，沒有衝突檔
    - 未驗證：移除 symlink 與 `config/` 後仍正常同步，移除後還沒有再改設定來確認。鏡像從更新後就已關閉，移除前的同步也沒有用到這些檔案
