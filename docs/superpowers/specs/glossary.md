# 術語表

fork 功能的術語與對應的程式碼名稱。命名衝突時以本表為準；上游已有的名稱沿用上游。

## 資料夾同步

設計見 [2026-12-24-folder-sync.md](2026-12-24-folder-sync.md)。標「新增」的名稱在對應的 task 完成前不存在。

| 術語 | 程式碼名稱 | 意思 |
|---|---|---|
| 資料夾同步 | `FolderSync` | 透過使用者選的資料夾，在多台 Mac 之間同步內容的功能。介面英文為 Folder Sync |
| 同步資料夾 | `folderSyncFolder` | 使用者選的資料夾，由 Synology Drive 之類的工具負責傳送。沒有設定代表功能關閉 |
| Mac 檔案 | `FolderSyncDocument` | 一台 Mac 發布的 JSON 檔，包含它知道的所有項目與刪除記號。只有那台 Mac 會寫入 |
| 項目 | `FolderSyncItem` | 一筆可同步的內容，例如一個快速連結，或整份我的最愛清單。以來源與 key 識別 |
| 來源 | `FolderSyncSource`、`FolderSyncSourceID` | 一種內容的讀取與套用方式，以及它在檔案中的名稱。沿用上游的 `SyncSource` 實作時加上一層包裝 |
| 內容版本 | `SyncVersion`（上游） | 內容的雜湊；內容相同，版本就相同 |
| 戳記 | `FolderSyncStamp` | 決定哪個版本勝出的資訊：種類、時間與 Mac 識別碼 |
| 既有內容 | `FolderSyncStamp.Kind.baseline` | 加入同步時就在這台 Mac 上、資料夾中沒有相同版本的內容，排序低於加入後的任何操作 |
| 操作 | `FolderSyncStamp.Kind.edit` | 加入同步後的新增、修改或刪除 |
| 刪除記號 | `FolderSyncItem.payload == nil` | 表示項目已被刪除的紀錄。檔案或項目不存在不代表刪除 |
| 本機版本 | `localVersion` | 最後一次讀到的本機內容的版本，用來判斷使用者是否改過 |
| 快捷鍵衝突 | `HotKeyConflict` | 同步來的按鍵在這台已被其他項目使用，或兩個同步項目使用相同的按鍵 |
| 加入 | `join`（上游用語） | 某個來源在這台 Mac 第一次、停用後再啟用，或換資料夾後，和資料夾中的內容合併 |
| 暫停 | `FolderSyncStatus.paused` | 同步資料夾不存在時的狀態。本機修改照常記錄，恢復後再發布 |
| 設定來源 | `SettingsFolderSyncSource`、`FolderSyncSourceID.settings` | 把 `settings.json` 的一般設定逐項同步的來源，不含快捷鍵、別名與隱藏狀態。和 iCloud 用的 `SettingsSyncSource`（上游）不同。設計見 [2026-12-26-folder-sync-settings.md](2026-12-26-folder-sync-settings.md) |
| 隱藏項目 | `HiddenItemsSyncSource`、`FolderSyncSourceID.hiddenItems` | 在設定中取消顯示於啟動器的 app、系統設定面板、系統動作或內建指令 |
| 設定檔鏡像 | `settingsFileEnabled`、`SettingsFileRepository`（上游） | 把設定寫入 `~/.config/tinycast/settings.json` 並套用其編輯的上游功能。選了同步資料夾時關閉。介面英文為 Settings File |
| 等待清單 | `launcherWaitingRecords`（上游） | 鏡像保留的紀錄：不在這台的 app 或系統設定面板的快捷鍵、別名與顯示設定 |
| 內容資料夾 | `ContentFolderKind` | 筆記或文字片段存放檔案的資料夾。選了同步資料夾時是其中的 `Notes` 與 `Snippets`。設計見 [2026-12-26-content-in-sync-folder.md](2026-12-26-content-in-sync-folder.md) |
| 帶入 | `ContentFolderMove.bring` | 把內容資料夾原本位置的檔案複製到同步資料夾，不覆蓋已有的檔案 |
| 切換 | `ContentFolderCoordinator` | 帶入完成後，把設定、文字片段的紀錄與 store 一起改到新位置 |
| 收尾 | `ContentFolderMove.finish` | 切換後補上最後一刻的修改，並把本機預設資料夾中已帶入的原檔移到垃圾桶 |
| 搬移紀錄 | `ContentFolderMove.Journal` | 每個檔案帶入到哪裡、是否完成的紀錄，讓中斷後能接續。做完後刪除 |

## 介面語言

設計與介面用詞的對照見 [2026-12-26-languages.md](2026-12-26-languages.md)。

| 術語 | 程式碼名稱 | 意思 |
|---|---|---|
| 介面語言 | `AppLanguage`（上游） | Tinycast 自己的介面使用的語言，只有英文與繁體中文。和系統語言（`SystemLanguages`）、聽寫語言（`DictationLanguage`）是不同的概念 |
