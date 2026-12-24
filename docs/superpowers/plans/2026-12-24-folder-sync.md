# 以資料夾同步取代 iCloud 同步：task 文件

目標：fork 沒有 iCloud 同步可用，改把要同步的內容放在使用者選的資料夾，由 Synology Drive 之類的工具在多台 Mac 之間同步。

狀態：待規劃。T1 決定範圍後寫設計文件，並把後續的實作 task 補進這裡。

## 現況

| 內容 | 目前的存放方式 | 不改程式能不能同步 |
|---|---|---|
| 筆記、snippets | 每項一個檔案，資料夾可在設定中選擇 | 可以，已支援 |
| 偏好設定、快捷鍵、別名、視窗版面 | `~/.config/tinycast/settings.json`（在設定中開啟後才有） | 可以同步這個檔案；程式會跟隨 symlink，所以檔案也能實際放在別的資料夾 |
| 快速連結 | `quicklinks.sqlite3` | 不行 |
| AI 對話紀錄 | `ai-chats.sqlite3` | 不行 |
| 剪貼簿歷史（文字、圖片） | `clipboard.sqlite3` 與 `images/` | 不行 |
| AI 指令、自訂 quick action | `chat-presets.json`、`quick-actions.json` | 不行，路徑固定 |
| 我的最愛、fallback 順序、MCP server 清單、聽寫設定 | 待 T1 確認 | 待 T1 確認 |
| 鑰匙圈中的 API key 與憑證 | 鑰匙圈 | 不同步，維持現狀 |

已知的限制：

- **不能直接同步 SQLite 檔**。資料庫由主檔、`-wal`、`-shm` 組成，執行中逐檔同步會得到不一致的版本，可能損毀。也因此不能把整個 Application Support 資料夾搬進同步資料夾。
- **同一個檔案不能有兩套同步工具**。`settings.json` 若已由其他工具同步，要先停掉才能換成 Synology Drive，否則會互相覆寫。
- **同步工具會產生衝突檔**，也可能在檔案還沒下載完時觸發變更。資料夾暫時不存在時，不能當成內容全部被刪除。

## 可沿用的程式

`Features/CloudSync/` 已把「各功能提供哪些項目」（`SyncSource`）和「如何傳送」（`CloudSyncSession`，使用 CloudKit）分開。候選做法是保留 `SyncSource`，另寫一個以資料夾傳送的 session：每項一個 JSON 檔，沿用既有的合併與刪除規則。是否可行由 T1 確認。

## Task

- [ ] **T1** 決定範圍與做法，寫出設計文件
  - 狀態：未開始；必要
  - 範圍：
    - [ ] 和使用者確認下方「待使用者決定」的項目
    - [ ] 查清現況表中「待 T1 確認」的內容，以及 `SyncSource` 能否脫離 CloudKit 使用
    - [ ] 寫 `docs/superpowers/specs/` 的設計文件與術語表，補上後續 task
  - 依賴：無
  - 驗收：使用者同意設計文件，每條行為規則都有驗收範例，包含兩台 Mac 同時修改、刪除、離線後重新連線，以及資料夾消失

- [ ] **T2** 把 `settings.json` 改放同步資料夾
  - 狀態：未開始；選用，不需要改程式，可以先做
  - 範圍：
    - [ ] 使用者停用這個檔案目前的同步工具
    - [ ] Claude 備份後把檔案搬到同步資料夾，在原位置建立 symlink
  - 依賴：使用者決定由哪個工具同步
  - 驗收（實機）：在 app 改一項設定後，同步資料夾的檔案跟著更新，symlink 仍存在；直接修改同步資料夾的檔案後，app 會套用

## 待使用者決定

1. 要同步哪些內容。建議先做快速連結、AI 指令、quick action 與我的最愛；AI 對話和剪貼簿歷史變動頻繁，也可能含敏感內容，另外決定。
2. 會同時使用幾台 Mac，它們是否都裝 fork。
3. `settings.json` 由哪個工具同步。
