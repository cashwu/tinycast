# 擴充功能表單欄寬測試失敗：task 文件

T1 做完時要符合[完成條件](../../tdd.md#6-完成條件)。

## 問題

`ExtensionUIAppKitTests` 的 `extensionFormFitsRequestedColumns` 在這台電腦（macOS 27.3.1）上每次都失敗，單獨執行也一樣。原因還沒查。

- 失敗的輸入：`columns` 為 4 與 `.max`、寬度 750，兩組都預期排成 4 欄。其他 4 組輸入通過。
- 失敗的斷言：同一列各欄位的寬度差要小於 1 pt。欄數的斷言通過。

影響：每次完整驗證都有一個失敗，要重新分辨是不是新問題。

重現：

```sh
xcodebuild test -project Tinycast.xcodeproj -scheme Tinycast -destination "platform=macOS,arch=arm64" -derivedDataPath build/DerivedData -parallel-testing-enabled NO -quiet -only-testing:TinycastTests/ExtensionsSuite/UI/ExtensionUIAppKitTests
```

## Task

- [ ] **T1** 查出欄寬不一致的原因並處理
  - 狀態：未開始；必要
  - 範圍：
    - [ ] 量出兩組輸入中各欄位的實際寬度，判斷是表單排版的問題，還是測試的預期不適用於這個 macOS 版本
    - [ ] 確認上游較新的正式版有沒有修正。已修正時等下次同步，不自己改，以減少合併衝突
    - [ ] 上游沒有修正時，把原因與做法交給使用者決定，再修改
  - 不含：擴充功能表單的其他排版調整
  - 介面變更：無
  - 依賴：無
  - 驗收：6 組輸入都通過，而且沒有放寬或略過有效的斷言
  - 驗證層級：單元測試，最後跑完整驗證
