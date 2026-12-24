# fish 的命令列工具查詢：task 文件

T1 做完時要符合[完成條件](../../../tdd.md#6-完成條件)。範圍小，規則直接寫在這裡，不另寫設計文件。

## 問題

`ExecutableLocator.shellLookup` 以登入 shell 查詢工具路徑，答案寫在 `tinycast-locator:` 之後，並要求該行以這個標記開頭。使用者的 fish 設定會在啟動時輸出游標控制字元，而且不換行，所以標記前面多了 `ESC[6 q`，正確的答案被當成雜訊丟掉。

影響：

- 以完整路徑設定的 MCP server 顯示「was not found on this Mac」。原因：查詢失敗後的備用搜尋只認工具名稱，不認完整路徑。
- 只裝在 fish 的 PATH 中、不在備用搜尋目錄的工具找不到。
- `MCPStdioTests` 在這台電腦上有 7 個測試失敗。

重現（fish）：

```fish
fish -ilc 'printf "tinycast-locator:%s\n" (command -v -- $argv[1])' /bin/ls </dev/null | command cat -v
```

## 規則與驗收範例

- **R1**：標記可以出現在行內任何位置，取標記之後的內容。多行都有標記時取最後一行。
- **R2**：標記之後不是絕對路徑，或沒有標記時，視為找不到，和現在相同。

| 編號 | shell 輸出 | 結果 |
|---|---|---|
| E1 | `ESC[6 q` 緊接 `tinycast-locator:/bin/ls`，換行後再輸出 `ESC[2 q` | `/bin/ls` |
| E2 | 前後各有一行一般文字，中間是標記行 | `/bin/ls` |
| E3 | 只有控制字元與一般文字，沒有標記 | 找不到 |
| E4 | 標記之後是空的 | 找不到 |

## Task

- [x] **T1** 查詢結果不受 shell 的控制字元影響
  - 狀態：已完成；必要
  - 範圍：
    - [x] 新增測試，先確認 E1 以預期原因失敗
    - [x] 修改 `Tinycast/Platform/Processes/ExecutableLocator.swift` 解析輸出的部分
  - 不含：查詢指令、備用搜尋目錄、逾時的行為；修改使用者的 fish 設定
  - 介面變更：無
  - 依賴：無
  - 驗收：R1、R2、E1–E4；`MCPStdioTests` 原本失敗的 7 個測試通過
  - 驗證層級：單元測試。在暫存目錄建立名為 `fish` 的假 shell 腳本，輸出各範例的內容，傳入 `shellLookup(_:shell:)`，不執行使用者的 shell。最後跑完整驗證
