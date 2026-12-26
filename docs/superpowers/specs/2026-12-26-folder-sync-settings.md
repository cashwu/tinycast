# 偏好設定併入資料夾同步：設計

狀態：使用者已同意，尚未實作。task 見 [2026-12-26-folder-sync-settings.md](../plans/2026-12-26-folder-sync-settings.md)，術語見 [glossary.md](glossary.md)。

這份設計延伸 [資料夾同步](2026-12-24-folder-sync.md)（以下稱「原設計」），規則與範例的編號接續原設計。沒有提到的行為都照原設計。

## 要解決的問題

跨機同步目前分成兩套：偏好設定靠 `settings.json` 鏡像，加上每台 Mac 手動建立的 symlink；其他內容靠資料夾同步。備份頁因此有兩個看起來重複的區段，新 Mac 也要設定兩次。`settings.json` 以整個檔案為單位，兩台同時改設定時，一邊的修改會被蓋掉。

成功條件：

- 每台 Mac 只要在「資料夾同步」選一次資料夾，偏好設定就跟著同步，不需要 symlink，也不需要另一個開關。
- 目前寫在 `settings.json` 的設定全部繼續同步。
- 備份頁只剩資料夾同步、匯出與匯入。

## 不做

- **繼續用 `settings.json` 同步或編輯**：使用者決定停用。原因：檔案不存在時，無法分辨是還沒下載還是還沒建立，要另外加等待狀態與處理按鈕。
- **刪除 `settings.json` 鏡像與 Not Included 的程式碼**：只隱藏入口。原因：上游常改，刪掉後每次合併都會衝突。
- **選擇哪些設定要同步**：全部同步，和現在相同。
- **同步目前不在 `settings.json` 的設定**：例如登入時開啟、授予權限的開關（snippets、行事曆、extension 等）。原因：這些要在每台 Mac 自己開啟。
- **自動匯入舊的 `config/settings.json`**：每台 Mac 的 `UserDefaults` 已有完整設定。原因：只有升級時用一次，改由升級步驟先確認兩台一致。
- **同步更多項目的快捷鍵與別名**：自訂指令、snippets、Apple 捷徑與 extension 指令維持不同步，原因見原設計。
- **同步其他項目的隱藏狀態**：視窗指令、版面、room、自訂尺寸、快速連結與 quick action 是否在啟動器中隱藏，目前也不在 `settings.json`。

## 做法

`settings.json` 的內容分成兩類，都放進現有的 Mac 檔案，檔案格式與 `schemaVersion` 不變。

| 內容 | 來源 | 單位 |
|---|---|---|
| 一般設定，以及視窗版面、room 與自訂尺寸的清單 | 新增 `settings` | `settings.json` 的每個 key 一項 |
| app、系統設定面板、系統動作、內建指令、視窗管理的快捷鍵，以及啟動器與聽寫的快捷鍵 | 擴大現有的 `hotKeys` | 每個快捷鍵一項 |
| 上述項目的別名（啟動器與聽寫沒有別名） | 擴大現有的 `aliases` | 每個別名一項 |
| app、系統設定面板、系統動作與內建指令是否在啟動器中隱藏 | 新增 `hiddenItems` | 每個隱藏的項目一項 |

快捷鍵與別名不以 `settings.json` 的 key 為單位。原因：所有 app 的快捷鍵都在同一個 key，整份比較時，兩台各改一個 app 就會互相蓋掉；它們的文字也隨 Hyper Key 與鍵盤配置改變，會產生不是使用者做的修改。現有的 `HotKeySyncSource` 直接存按鍵，也已處理衝突（R17）與不在本機的項目（R8）。

- `settings` 的 `key` 是 `SettingsFileKey` 的 raw value，`payload` 是 `SettingsFileFormat.render` 對這一個 key 的輸出，以 `AppCore.settingsBindings` 讀寫。
- 只放快捷鍵、別名與隱藏狀態的 key 不列入 `settings`：`SyncSettingScope` 歸為 `hotkeysAndAliases` 的，扣掉 4 個 Hyper Key 設定。原因：這份分類由上游以 exhaustive switch 維護，新增 key 時一定會決定類別。
- 視窗版面、room 與自訂尺寸的 `payload` 去掉每筆的 `shortcut` 與 `alias`。寫入時缺少的欄位會保留本機的值，這是現有的行為。
- `hotKeys` 的 key 沿用 `HotKeyAction.entryID`，沒有的（啟動器、聽寫、app、系統設定面板）用 `defaultsKey`。`aliases` 與 `hiddenItems` 用 `preferenceKey`。
- 來源的順序是：快速連結、AI 指令、quick action、清單、設定、別名、隱藏、快捷鍵。版面要先存在，才能套用它的別名與快捷鍵。

舊版 Tinycast 會略過不認得的來源（R12），也不會套用 app 等項目的快捷鍵與別名（R8），其他內容照常同步。

## 行為規則

- **R23 同步的範圍**：目前 `settings.json` 中的內容全部同步，包含功能開關、語言與資料夾位置。`SyncSettingScope` 只用來分出快捷鍵與別名，不用它排除各台 Mac 自己的設定。
- **R24 加入**：
  - 每個設定都有值，所以 R7 表示新加入的 Mac 會採用先加入的 Mac 的全部設定，包含停留在預設值的。
  - 快捷鍵、別名與隱藏狀態逐項合併：只有一台有的保留，兩台都有的以先加入的為準。
- **R25 新出現的設定**：`settings` 中這台第一次讀到的 key（本機版本是空的），不算使用者的操作。已有其他 Mac 的版本時採用它，包含更新前就收在自己檔案中、當時還不認得的版本；沒有時以既有內容加入，時間是讀到的當下。原因：每次合併上游都可能新增設定；若算成操作，較晚更新的 Mac 會用預設值蓋掉其他 Mac 已改好的值。
- **R26 不認得的設定**：這台的版本不認得的 key 不套用、也不當成刪除，版本原樣保留在自己的檔案中，和 R8 相同。
- **R27 升級後的第一次記錄**：從舊版升級時，`aliases` 與 `hotKeys` 已加入，但舊版從未記錄過 app、系統設定面板、系統動作、內建指令、視窗管理、啟動器與聽寫的項目。這些種類視為原本不在本機，第一次記錄時照 R28 的「重新出現」處理。原因：原本就在的快捷鍵與別名若算成操作，較晚更新的 Mac 會蓋掉先更新的 Mac 之後的修改。
  - 兩個來源各自在本機狀態中標記「已用新範圍記錄過」。來源可以使用、並完成第一次記錄後才標記，同步資料夾是否存在不影響；標記後的新增與修改都算操作。以加入的方式讀取時也一併標記。
  - 快速連結與 quick action 依種類排除，照常記錄操作，包含舊版結束前才新增的。
  - `hiddenItems` 在 `aliases` 已加入、而 `settings` 還沒加入時加入，不套用 R7 的「恢復加入前被刪除的項目」，否則先更新的 Mac 取消隱藏的項目會再次隱藏。這個條件在任何來源加入之前先判斷。
- **R28 app 不在這台**：app 已解除安裝，或系統設定面板不在啟動器索引時，視為項目不在本機（R8）：缺少它的快捷鍵、別名與隱藏狀態不算刪除。app 在搜尋範圍外但仍安裝時，算在本機。app 是否安裝，以啟動器索引或 LaunchServices 給的位置在磁碟上確實存在為準。啟動器索引改變時觸發同步。
  - **重新出現**：只適用於 app 與系統設定面板。它們從不在本機變回在本機後，第一次讀到的內容不算操作。已有版本時採用該版本，包含刪除記號；沒有時以既有內容加入。這些項目不套用 R7 的恢復。原因：拔掉外接磁碟或用 Finder 移除 app 後，本機仍留著舊的別名與隱藏狀態，若算成操作，會蓋掉其他 Mac 這段期間的修改。快速連結、quick action、版面、room 與自訂尺寸維持 R8：刪除時已一併清除別名與快捷鍵，再出現時的內容來自使用者，例如匯入備份，所以算操作。
  - **自動清除**：Tinycast 因為 app 不在而清除快捷鍵，或解除安裝 app 時清除快捷鍵、別名與隱藏狀態，當下就把這些項目記為不在本機，不等到同步時再判斷。原因：同步在 1 秒後才執行，app 更新時可能已經回來，索引與 LaunchServices 也可能晚幾秒才更新；只在同步時判斷，會把清除當成使用者的操作並傳到其他 Mac。
- **R29 不能使用的值**：這台不接受的值（例如已移除的語言）只略過該部分並寫入 log，不重試，也不改動其他 Mac 的版本。
- **R30 快捷鍵衝突**：照 R17。app、系統動作等現在也是同步的項目，所以和快速連結使用相同按鍵時，由較晚設定的得到按鍵，每台結果相同。R17 的「不同步的項目」是自訂指令、snippets、Apple 捷徑、extension 指令，以及不在本機的項目。同步的項目互相比較時，也要套用現有的「聽寫按住說話」規則：按住的修飾鍵和連按同一個修飾鍵算衝突。原因：聽寫以前不同步，由另一段檢查處理；現在改走這裡，漏掉的話聽寫會無聲失效。
- **R31 不和鏡像並存**：選了同步資料夾時關閉 `settingsFileEnabled`，啟動時也一樣，並在讀取 `settings.json` 之前就關閉。磁碟上的檔案留在原處，不再讀寫；之後停止資料夾同步也不會重新打開。同時丟棄鏡像留下的等待清單（`launcherWaitingRecords`），包含記憶體中的，否則停止同步後，舊紀錄會蓋掉同步來的快捷鍵與別名。沒有選資料夾時都不改變。原因：同一份設定不能有兩套同步。

`folderSyncFolder` 與 `settingsFileEnabled` 都不是 `SettingsFileKey`，不會被同步。

## 介面

備份頁由上到下是：匯入結果（有的話）、Folder Sync、Export、Import。

- 隱藏 Not Included 區段。Settings File 區段只在鏡像仍開著時顯示，讓沒有選資料夾的使用者能關閉它；關閉後不再出現。兩者都從設定搜尋移除。
- 尚未選資料夾時的說明加上偏好設定，並說明會採用資料夾中已有的設定，包含剪貼簿與 AI 對話的保留期限（R24）。
- 已選資料夾後的狀態、按鈕、提示與衝突列表不變。
- 設定搜尋的 Folder Sync 項目加入 `settings`、`preferences` 等關鍵字。
- 修改的文字補齊繁體中文。

## 模組與介面變更

| 檔案 | 變更 |
|---|---|
| `FolderSyncSourceID` | 在 `fallbacks` 之後加入 `settings`，在 `aliases` 之後加入 `hiddenItems` |
| 新檔 `FolderSync/Service/SettingsFolderSyncSource.swift` | 以 `SettingsBindingSet` 讀寫一般設定，藏住 key 的分類與清單欄位的處理 |
| 新檔 `FolderSync/Service/HiddenItemsSyncSource.swift` | 讀寫 `VisibilityStore` 的隱藏項目 |
| `FolderSyncSource` | 新增一個有預設值的成員，表示來源的 key 一定有值（R25）。其他來源不變 |
| `FolderSyncStateStore` | 每個項目記錄「不在本機」，每個來源記錄「已用新範圍記錄過」。舊的狀態檔沒有這兩個欄位時視為否，不能因此讀取失敗 |
| `FolderSyncSession` | 依 R25、R27、R28 記錄第一次讀到與重新出現的項目；其他 Mac 的 app 或系統設定面板項目，第一次收到時不在本機，也要記錄。新增一個方法，把指定的項目記為不在本機 |
| `FolderSyncCoordinator` | 新增 `appWasRemoved`，接收自動清除的項目並交給 session。狀態檔還沒開啟時先保留，在第一次記錄之前寫入 |
| `FolderSyncOwners` | 判斷哪些項目同步、是否在本機，範圍從快速連結與 quick action 擴大到「做法」表格中的項目。「是否在本機」由三個來源共用；各來源同步哪些種類不同，`hiddenItems` 只含 app、系統設定面板、系統動作與內建指令。先以 `CommandID` 判斷內建指令，因為 `quit` 有別名但沒有 `HotKeyAction` |
| `HotKeySyncSource`、`AliasSyncSource` | 範圍改由 `FolderSyncOwners` 決定，不看動作的型別；同步項目之間的比較加上聽寫規則（R30） |
| `HotKeyManager` | `removeAppBindings` 回傳清除了哪些 app。把「兩個動作的按鍵是否衝突」（含聽寫規則）開放給 `HotKeySyncSource`，`conflictingAction` 改用同一份，行為不變 |
| `LauncherSettingsFile` | 新增一個方法，丟棄等待清單（R31） |
| `AppCore+FolderSync.swift` | 建立兩個新來源，並把 app 在索引與 LaunchServices 中的位置、視窗管理的 store 交給 `FolderSyncOwners`。位置是否存在由 `FolderSyncOwners` 檢查，測試才能驗到 E75 |
| `AppCore` | 依 R31 關閉鏡像、丟棄等待清單；掃描後把 `removeAppBindings` 清除的 app 交給 `appWasRemoved` |
| `UninstallCoordinator` | 解除安裝後清除快捷鍵、別名與隱藏狀態時，呼叫 `appWasRemoved` |
| `BackupSettingsView`、`SettingsSearchCatalog`、`FolderSyncSection` | 「介面」一節的變更 |

呼叫端只有 `AppCore+FolderSync.swift` 多建立兩個來源：

```swift
SettingsFolderSyncSource(bindings: settingsBindings)
HiddenItemsSyncSource(visibility: visibility, owners: owners)
```

落選的做法：

- **同步整個 `settings.json`**：原因見「不做」。
- **每個 key 一項，包含快捷鍵與別名**：不同 app 的修改會互相蓋掉，還要另外處理 Hyper Key 的文字、衝突重試與不在本機的 app。
- **直接沿用 `SettingsSyncSource`**：它排除功能開關、語言與資料夾，快捷鍵也以整個 key 為單位。

接受的取捨：不能再用編輯器改設定，換取單一入口、逐項合併與不需要 symlink。

查過、不需要改的使用者：

- `SettingsSyncSource`、`SyncSettingScope`、`HotKeySettingsFile`：維持原樣，仍供鏡像與 iCloud 同步的程式碼使用。
- `SettingsBackup`：備份內容不變。匯入備份等於使用者在這台的操作，會同步到其他 Mac。
- `SettingsTests` 的端對端測試：直接開啟 `settingsFileEnabled`，沒有選同步資料夾，依 R31 照常運作。
- 設定視窗程序：只寫入 `UserDefaults`，同步仍只在主程式執行。

會受影響的既有測試與範例：

- 原設計的 E8：占用 ⌘2 的「某個 app」要改成不同步的項目，例如 snippet，因為 app 的快捷鍵現在也會同步。其他用 app 占用按鍵的測試不用改：測試用的 Mac 沒有開啟新範圍時，app 仍是不同步的項目。
- `everySourceKeepsItsNameInTheFile` 要加上兩個新來源。
- 檢查項目數量的測試不應因設定來源而改變：測試用的 Mac 預設不加入新來源，由新測試開啟。

## 驗收範例

A、B 都已加入，加入順序是 A、B。

| 編號 | 規則 | 情境 | 預期結果 |
|---|---|---|---|
| E51 | R23 | A 改變外觀、語言、關閉表情符號功能，並改變筆記資料夾 | B 的四項都跟著改變 |
| E52 | R1、R23 | A 在 10:00 離線改外觀，B 在 10:05 離線改剪貼簿保留天數，之後都連線 | 兩台都有兩項修改 |
| E53 | R1 | A 在 10:00、B 在 10:05 離線各改外觀 | 兩台都是 B 的外觀 |
| E54 | R24 | A 的保留天數是預設值，Safari 是 ⌘1；C 改過保留天數，Mail 是 ⌘2，之後才加入 | 兩台的保留天數都是預設值，Safari 是 ⌘1、Mail 是 ⌘2 |
| E55 | R25、R26 | A 更新後出現新設定並改了值；B 較晚更新，第一次認得這個設定。B 更新前已同步過 A 的檔案，以及沒有同步過，各一次 | 兩次都是 A 改過的值 |
| E56 | R25 | A、B 先後更新，都沒有改過新設定；之後 B 修改它 | 兩台都是 B 的值 |
| E57 | R26 | A 的檔案有 B 不認得的設定；B 改變外觀並同步 | B 的檔案仍有該設定，戳記不變；A 的值不變 |
| E58 | R23 | 兩台離線時，A 設定 Safari 的別名，B 設定 Mail 的快捷鍵並在啟動器隱藏 Notes | 連線後兩台都有三項修改 |
| E59 | R30 | B 離線時，A 把 ⌘1 從 Safari 搬到快速連結「Jira」；另一次搬回來；再一次兩者互換快捷鍵 | B 重新連線後，三次的結果都和 A 相同，沒有衝突 |
| E60 | R30 | A 在 10:00 離線把 ⌘1 給 Safari，B 在 10:05 離線把 ⌘1 給「Jira」 | 兩台都是「Jira」用 ⌘1、Safari 沒有快捷鍵，並列出衝突；之後不再重跑同步，也不寫入檔案 |
| E61 | R30 | 接續 E60，使用者在 A 把 Safari 改成 ⌘2 | 兩台都是「Jira」⌘1、Safari ⌘2，衝突消失 |
| E62 | R29 | A 的檔案中 `general.language` 是 B 不接受的值 | B 的語言不變，其他設定照常套用；B 的檔案保留 A 的版本，之後不再重試 |
| E63 | R28 | 兩台的 Safari 都有別名與快捷鍵；B 解除安裝它，重新啟動 Tinycast 與不重新啟動各一次，之後又裝回來 | A 的別名與快捷鍵不變；B 裝回後恢復 |
| E64 | R28 | B 仍安裝 Safari，使用者清除它的別名 | A 的別名也清除 |
| E65 | R31 | 鏡像開著並選好資料夾時啟動；`settings.json` 的內容和目前設定不同 | 鏡像關閉，`settings.json` 沒有被套用也沒有被改寫；停止同步後鏡像仍是關閉 |
| E66 | R31 | 鏡像開著、沒有選資料夾 | 鏡像照常運作，備份頁看得到 Settings File；使用者關閉後該區段消失 |
| E67 | R14、R23 | B 的 AI 是關閉的，A 開啟 AI 並新增一個 AI 指令 | B 的 AI 開啟，並出現該指令；沒有任何 AI 指令被當成刪除 |
| E68 | R16 | 設定沒有改變時重新啟動並同步 | 沒有寫入任何設定或檔案 |
| E69 | R27 | A 更新後把 Safari 從 ⌘1 改成 ⌘2；B 仍是 ⌘1，較晚更新 | 兩台都是 ⌘2。A 改為清除、把 ⌘1 搬到 Mail，或取消隱藏某個 app 時，B 更新後兩台也都和 A 相同。B 更新後第一次啟動時資料夾不存在，或快速連結的資料庫無法讀取，之後才恢復，結果也一樣 |
| E70 | R8、R23 | A 新增一個有別名與快捷鍵的視窗版面，之後刪除 | B 先出現該版面、別名與快捷鍵；刪除後三者都清除 |
| E71 | R23 | A 開關 Hyper Key 的 Include Shift，並有使用 Hyper Key 的 app 快捷鍵 | B 的設定與快捷鍵都和 A 相同，之後沒有檔案再被改寫 |
| E72 | R31 | 等待清單中有鏡像留下的 Safari 紀錄，選了資料夾後安裝 Safari | 等待清單的紀錄不套用，Safari 採用同步資料夾中的版本；之後停止同步並重新掃描 app，也不變 |
| E73 | R30 | A 把聽寫設為按住右 ⌘ 說話，B 離線把 Safari 設為連按兩下 ⌘ | 最後兩台都只有較晚設定的有快捷鍵，並列出衝突。聽寫設定在套用後才生效，所以衝突可以到下一次同步才出現 |
| E74 | R23 | A 在啟動器隱藏一個視窗版面 | B 的該版面仍然顯示 |
| E75 | R28 | B 用 Tinycast 解除安裝 Safari，索引與 LaunchServices 仍列出它，但檔案已不在 | A 的 Safari 別名、快捷鍵與隱藏狀態不變 |
| E76 | R27 | B 更新後第一次啟動時資料夾不存在；A 在 09:00 給 Notes ⌘4，另一次設定後又清除；B 在 10:00 給原本沒有快捷鍵的 Notes ⌘5，之後資料夾恢復 | 兩次的兩台都是 ⌘5 |
| E77 | R27 | 快速連結「Jira」的別名曾被清除；B 在舊版結束前 1 秒內重新加上別名，之後更新。另一次改為修改既有的別名 | 兩次 A 都得到 B 的別名 |
| E78 | R28 | 兩台都有 AppX 的別名與快捷鍵，也都隱藏它。B 拔掉裝著 AppX 的外接磁碟，A 改別名、清除快捷鍵並取消隱藏，B 接回磁碟；拔除期間 B 重新掃描 app 與沒有掃描，各一次 | 兩台都和 A 相同 |
| E79 | R27、R28 | A 更新後清除 AppX 的別名；B 更新並完成第一次同步時磁碟沒接，之後才接上 | 兩台的 AppX 都沒有別名 |
| E80 | R28 | B 更新 AppX 時它短暫消失，掃描清除了它的 ⌘1，同步執行前 AppX 又出現；清除發生在狀態檔開啟之前與之後，各一次 | A 的 ⌘1 不變，B 恢復 ⌘1 |
| E81 | R28 | B 裝回 AppX 並同步後，使用者把它的別名改成 `y` | 兩台都是 `y` |
| E82 | R8、R28 | B 匯出備份後，修改快速連結「Jira」的別名與快捷鍵，再刪除「Jira」並同步，之後匯入備份。另一次改用視窗版面 | 兩次的兩台都是備份中的別名與快捷鍵 |

## 待驗證

用 Tinycast 解除安裝 app 時，檔案移到垃圾桶與清除快捷鍵的先後，以及 LaunchServices 是否會改回報垃圾桶中的位置，只能在實際的 app 上確認，由 T3 在 `Tinycast Dev` 檢查 E63 與 E75。不論結果如何，R28 的自動清除都不會把刪除傳到其他 Mac；要確認的是這台有沒有留下已解除安裝 app 的別名或快捷鍵。有的話，修正判斷方式並補上測試。

## 已知限制

- 視窗版面、room 與自訂尺寸各以整份清單為單位；兩台離線時都修改，只留下較晚的那一份。
- 新加入的 Mac 採用較短的保留期限時，會立刻刪除過期的剪貼簿歷史與 AI 對話。匯入 `settings.json` 也是這樣。已在使用的兩台設定相同，不受影響。
- 改變 Include Shift 會改寫所有使用 Hyper Key 的快捷鍵，這算這台的操作，可能蓋過其他 Mac 離線時較早的修改。
- app 不在本機、也還沒收到其他 Mac 的版本時，無法知道它原本不在。例如 B 更新時外接磁碟沒接、同步資料夾也不存在，而磁碟先接回來，B 的舊值會算成操作。
- app 不在任何一台時改變 Include Shift，它重新出現後仍是舊的 Hyper 按鍵，要重新錄製快捷鍵。
- 不能使用的值在 app 更新後也不會重試，直到其他 Mac 再次修改。
- 停用 `settings.json` 後，不能再用編輯器或 dotfiles 工具改設定。
- 換回舊版時，舊版讀不懂本機同步狀態，會以新的 Mac 識別碼重新加入。

## 升級步驟

兩台更新期間，舊版仍用 `config/settings.json`，新版用資料夾同步，兩邊的偏好設定不互通，所以兩台要連續更新。更新前先讓兩台都執行、確認設定一致。先更新的 Mac 先加入，它的設定會成為共同版本（R24）。每台更新後，等備份頁顯示第一次同步完成再改設定；在那之前改的一般設定可能被共同版本取代，取消隱藏的項目也可能再次隱藏。

兩台都驗收後才移除 `~/.config/tinycast` 的 symlink 與同步資料夾中的 `config/`，移除前先備份。
