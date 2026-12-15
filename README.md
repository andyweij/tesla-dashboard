# Model Y 唯讀藍牙儀表 v0.1.5（代碼 25 壓縮回覆）

同一份 SwiftUI App，最低設定為 iOS 15，目標是讓 iPhone 7 或 iPhone 17 輪流直接連自己的 2026 Model Y；iPhone 7 和這一版實車配對尚未驗證。App 跑在前景，使用 Core Bluetooth，不走 Tesla Fleet API、沒有網路後端、遙測上傳、動作捷徑或控車介面。不是原車儀表的替代品。

## 預覽與實機安裝

1. 在 Mac 解壓縮，使用仍能部署到 iOS 15 的 Xcode 開啟 **ModelYDash.xcodeproj**。Apple 列出 Xcode 26.6 可對 iOS 15 以上實機除錯；請同時確認 Mac 的系統版本相容。Xcode 會下載固定版 SwiftProtobuf（首次建置須上網）。
2. 在目標 **ModelYDash → Signing & Capabilities** 選自己的 Team。若 Xcode 提示識別碼衝突，換成自己的唯一 Bundle ID。選擇接線的 iPhone 並按 Run。免費 Personal Team 的測試簽署會到期；依 Apple 說明通常 7 天後需重裝。也可先選模擬器，只驗證畫面，不能用來驗證這台車的 BLE。
3. 打開右上設定齒輪，先按 **開啟示範資料**。黃字「示範資料」表示數字不是車況。按「停止」後數字應清空。支援橫向及直向。

## 從 v0.1.4 或更早版本更新

v0.1.5 的變更：修正停在 P 檔也一直顯示「車機回覆超過藍牙大小上限（代碼 25）」、車速檔位與電量都是 —。
- 讀車速檔位與電量時，請求會告訴車機「可接受 zlib 壓縮回覆」，讓回覆縮小到車機藍牙上限內。App 先以 AES‑GCM 驗證回覆，再解壓縮，並檢查 Adler‑32 與 4096 位元組上限；未加密卻標示壓縮的回覆一律丟棄。
- 這個旗標不在 Tesla 公開協定文件內，依據是開源 ESP32 客戶端 [yoziru/tesla-ble](https://github.com/yoziru/tesla-ble)（引用 vehicle-command#472、#547 的回報，並在 Model 3 實測）。車主已在 2026 Model Y 實測 v0.1.5（7）：車速與電量可正常讀取，代碼 25 不再出現。
- 車速檔位仍回代碼 25 時，照常每 15 秒讀電量，不再整個卡住；電量讀得到就會顯示。
- 仍只用 Vehicle Monitor（role 5）唯讀金鑰，不需重新配對。


v0.1.4 的變更：修正配對成功（代碼 13）後按「連線讀車況」只顯示「讀取車況逾時」。
- 車速檔位與電量改成分開兩個請求（與 Tesla 官方 SDK `GetState` 一樣一次一類）。原本合併請求的加密回覆可能超過藍牙單筆 1024 位元組上限而被丟棄。
- 收到超過上限的封包時只丟棄該筆，不再整個關閉接收通道；原本一次丟棄就讓之後所有讀取都逾時。
- 電量讀取失敗只讓電量顯示 —，不中斷車速檔位。
- 車速新鮮度改用手機收到資料的時間，不受車機時鐘差影響。
- 金鑰驗證階段若車機回拒絕訊息，會顯示原因，不再無限等待；車上沒有這把金鑰時，會明確顯示「車輛尚未接受這支手機的唯讀金鑰」，不再被誤當成驗證通過。
- 逾時訊息改為「讀取車速檔位逾時」，方便回報。
- 車機回「錯誤碼」（signed message fault）時直接顯示代碼，不再被當成無法驗證的封包丟掉而變成逾時。
- 已知限制：Tesla 韌體回覆 `GetDriveState` 有約 350 位元組的上限，超過時回代碼 25（`MESSAGEFAULT_ERROR_RESPONSE_MTU_EXCEEDED`），導航中或較新韌體更常見（[vehicle-command#472](https://github.com/teslamotors/vehicle-command/issues/472)，仍未修）。App 遇到代碼 25 會顯示說明並繼續重試，不中斷連線。

v0.1.3 的變更：配對時辨識「金鑰已在車上」（代碼 13）、等待刷卡與讀車況時螢幕保持亮著，以及新增配對請求格式與回覆解析測試。

可解壓到新資料夾，不用先移除手機上的舊 App。使用相同的 Team 與 Bundle Identifier 即可覆裝，保留原本這個 App 的本機設定與金鑰。原廠 Tesla 手機鑰匙不受影響。v0.1.4 只在 Linux 上驗證了藍牙封包組裝邏輯，尚未在 Mac 上執行 `Checks/verify.sh`（含 iOS 模擬器建置），也尚未連車實測。

## 只測自己的車，先停在 P 檔

1. 車輛停妥且清醒，備妥原廠卡片鑰匙。從車內取得 VIN，只輸入 App，不傳給服務或聊天室。App 把 VIN 保存在本機設定，私鑰保存在這支手機的鑰匙圈、不與另一支同步。
2. 手機帶進車內，點 **申請唯讀配對** 並確認。App 只送出 **Vehicle Monitor (role 5)**，不會要求車主或駕駛角色；不更動原廠 Tesla App 的手機鑰匙。請求格式與 Tesla 官方 `tesla-control -ble add-key-request` 相同：未簽章、由卡片確認的新增鑰匙請求，直接經藍牙送出。
   - App 顯示「請求已送出」後，用已配對的原廠卡片在中控感應區感應，並依中控提示確認。
   - 等待期間（最多 40 秒）App 會讓螢幕保持亮著，請不要切到其他 App 或鎖定手機；App 進背景會中斷藍牙。
   - 結束時會顯示下列其中一種：
     - **車機回報接受**：請按「連線讀車況」驗證。
     - **車上已有這支手機的唯讀金鑰（代碼 13）**：先前已配對過，直接按「連線讀車況」。
     - **車機回報未接受（代碼 x/y）**：請記下代碼。App 不會改用權限較大的角色。
     - **沒收到車機最終回覆**：這不代表被拒絕。官方 SDK 送出後也不讀回覆，這個結果可能很常見。若中控已確認，按「連線讀車況」驗證。
   - 配對是否真的成功，一律以下一步「連線讀車況」為準：能建立加密連線並讀到車況，才算成功。
3. 回到 App 按 **連線讀車況**。務必先比對 P 檔和電量；若車不回傳速度欄位，顯示 —，不是假設為 0。要測原車車速，請乘客操作，和中控比對，駕駛不要操作手機。只測其中一台手機時，先讓另一台的 App 停止 BLE；兩台不同時間用，各自配對即可。
4. 連線後可將該手機設為飛航模式、關 Wi‑Fi、再打開藍牙重測。不需要 iPhone 17 轉送給 iPhone 7。按停止、App 進背景，或車速超過 3 秒沒更新時，車速不得留在畫面上。電量另按約 15 秒節奏取得，超過 35 秒清空。車速從車輛回報 mph 換為 km/h，未使用 GPS 補值。
5. 測試完成若不再使用，可在車輛中控 **控制 → 車鎖** 移除這個 App 新增的那把鑰匙；確認不要移除原有手機或卡片鑰匙。卸載 App 不等於從車輛撤銷授權。

## 檢查

- 在有 Swift 的環境執行 `bash Checks/verify.sh`，可執行讀數和逾時清除測試，以及配對請求格式與回覆解析測試（首次執行需上網下載 SwiftProtobuf）；若是有完整 Xcode 的 Mac，也會編譯模擬器用 App。
- 真實車輛是否接受 Vehicle Monitor、電量與車速欄位是否可讀，以及兩支實體 iPhone 的顯示與 BLE 穩定性，須用車主的實機驗證。沒有依使用者 VIN、Tesla 帳號或車載憑證編寫。
- 新版會區分藍牙連線、配對請求送出、唯讀金鑰驗證、讀取車況等階段。回報時只需貼狀態文字或代碼，不須貼 VIN、帳號或憑證。
- 上游：Tesla 官方 [Vehicle Command SDK 與 Vehicle Monitor 說明](https://github.com/teslamotors/vehicle-command/blob/main/pkg/protocol/protocol.md)。專案帶入 MIT [TeslaBLEKeyKit](https://github.com/misakatao/TeslaBLEKeyKit) `e186c5a2ade352b719cb53b92599619f2556b841`；此副本調整 iOS 15 目標，縮減可呼叫介面、關閉診斷輸出、限制逾時。車上的唯讀配對採用 Tesla 官方 SDK `SendAddKeyRequestWithRole`（`pkg/vehicle/security.go`）的卡片確認封包形式：`ToVCSECMessage` 以 `SIGNATURE_TYPE_PRESENT_KEY` 直接送出，不包 RoutableMessage。
