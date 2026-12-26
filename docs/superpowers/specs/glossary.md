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

## 介面語言

設計與介面用詞的對照見 [2026-12-26-languages.md](2026-12-26-languages.md)。

| 術語 | 程式碼名稱 | 意思 |
|---|---|---|
| 介面語言 | `AppLanguage`（上游） | Tinycast 自己的介面使用的語言，只有英文與繁體中文。和系統語言（`SystemLanguages`）、聽寫語言（`DictationLanguage`）是不同的概念 |
