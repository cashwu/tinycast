# 偶爾失敗的測試：task 文件

各 task 完成時要符合[完成條件](../../tdd.md#6-完成條件)。

## T1 的問題：停止自訂指令

`CustomCommandTests` 的 `stoppingKillsTheWholeCommandTreeAndSaysItStopped` 在電腦忙碌時偶爾失敗。

- 失敗的斷言：停止指令並收到 `.finished` 後，兩個子程序都應該已經不存在（`kill(pid, 0) == -1 && errno == ESRCH`），但 `kill(pid, 0)` 仍然成功。
- 出現頻率（2026-12-25，macOS 27.3，load average 約 21）：單獨依序執行 25 次都通過；同時執行 6 個、共 36 次，有 3 次失敗。同一份程式碼跑兩次完整測試，一次失敗、一次通過。

影響：完整驗證偶爾多一個失敗，要重新分辨是不是新問題。

可能的原因，還沒確認：

- 子程序已經終止，但系統還沒回收，這時 `kill(pid, 0)` 仍會成功。這種情況只是測試檢查得太早。
- shell 比子程序先結束，`ShellCommandRunner` 只等 shell，所以回報停止時子程序可能還在執行。這種情況是產品的行為。

重現時要同時執行多個，單獨執行通常會通過：

```sh
xcodebuild test -project Tinycast.xcodeproj -scheme Tinycast -destination "platform=macOS,arch=arm64" -derivedDataPath build/DerivedData -parallel-testing-enabled NO -quiet -only-testing:TinycastTests/CustomCommandsSuite/CustomCommandTests
```

## T2 的問題：資料夾同步的 E42

`FolderSyncSessionTests` 的 `anEditMadeWhileFilesAreReadSurvivesQuitting` 在高負載時偶爾以 `CancellationError` 失敗（2026-12-25，load average 約 37～118，10 次中有 1 次）。

測試要在合併結果存檔的期間模擬結束 app，做法是以 `Task.yield()` 反覆檢查。可能的原因，還沒確認：負載高時檢查的 task 沒有在存檔期間輪到執行，同步已經結束，檢查就被取消。

## T3 的問題：登入 callback 的 listener

`CallbackListenerTests` 的 `aCancelledSessionsCallbackCannotCompleteTheNextSignIn` 在一次完整測試中以 `listenerUnavailable` 失敗（2026-12-25）。之後單獨執行 40 次與再跑一次完整測試都通過，還沒有重現的方法。

測試關閉第一個 listener 後，立刻以同一個 port 4962 開啟下一個。可能的原因，還沒確認：

- `close()` 返回時系統還沒釋放 port。這種情況是產品的行為，取消登入後立刻重試也可能失敗。
- 其他程序正連著這個 port，例如會探測新 port 的開發工具。

## Task

- [ ] **T1** 查出子程序還在的原因並處理
  - 狀態：未開始；必要
  - 範圍：
    - [ ] 失敗時記下子程序的狀態（執行中，或已終止但還沒回收），判斷是測試檢查得太早，還是停止指令後真的留下子程序
    - [ ] 確認上游較新的正式版有沒有修正。已修正時等下次同步，不自己改，以減少合併衝突
    - [ ] 上游沒有修正時，把原因與做法交給使用者決定，再修改
  - 不含：自訂指令的其他行為
  - 介面變更：無
  - 依賴：無
  - 驗收：以上述的並行方式執行至少 100 次都通過；子程序沒有被終止時測試仍會失敗；不以固定的 sleep、重試整個測試或略過斷言達成
  - 驗證層級：單元測試，最後跑完整驗證

- [ ] **T2** 讓資料夾同步的 E42 測試不受負載影響
  - 狀態：未開始；非必要
  - 範圍：
    - [ ] 確認失敗的原因，改成能確定在存檔期間執行的做法
  - 介面變更：無
  - 依賴：無
  - 驗收：高負載下執行至少 50 次都通過；結束時把還沒套用的合併結果記成已套用時，測試仍會失敗；不以固定的 sleep、重試整個測試或略過斷言達成
  - 驗證層級：整合測試

- [ ] **T3** 查出 callback listener 重新開啟失敗的原因並處理
  - 狀態：未開始；非必要
  - 範圍：
    - [ ] 找出重現的方法，失敗時記下是誰占用 port，判斷是產品的行為還是外部程序造成
    - [ ] 確認上游較新的正式版有沒有修正。已修正時等下次同步
    - [ ] 上游沒有修正時，把原因與做法交給使用者決定，再修改
  - 介面變更：無
  - 依賴：無
  - 驗收：能重現的情況下，修正後執行至少 100 次都通過；不以固定的 sleep、重試整個測試或略過斷言達成
  - 驗證層級：單元測試，最後跑完整驗證
