# 成品同步到 iCloud：要你在 Apple 開發者網站做的三步

> 2026-12-20：第 1、2 步做完了（容器 `iCloud.org.domyweb.broccolicam` 建好、勾進 App ID），權限檔也接回專案。現在只需要看最後的「手機這邊」。

先講最省事的：匯出到照片的影片，只要手機的「iCloud 照片」是開的，本來就會同步到 iCloud，換手機、在 Mac 的照片 App 都看得到。檢查方式：手機「設定 › 你的名字 › iCloud › 照片」，「同步這部 iPhone」打開。

下面三步是讓 App 另存的那一份成品，出現在 iCloud 雲碟的「花椰菜相機」資料夾（電腦上的 iCloud 雲碟、別台手機的「檔案」App 都找得到）。上一版沒做成，是因為 GitHub 自動簽章用的 API 金鑰沒有權限建 iCloud 容器，要你用帳號登入網站手動建一次，之後就不用再管。

## 1. 建 iCloud 容器

1. 打開 https://developer.apple.com/account/resources/identifiers/list ，登入開發者帳號。
2. 右上角那個下拉選單（預設寫 App IDs）改成 **iCloud Containers**，按旁邊的藍色 ＋。
3. 選 iCloud Containers，按 Continue。
4. Description 填 `花椰菜相機`（只能英數字的話填 `Broccoli Cam`），Identifier 填 `iCloud.org.domyweb.broccolicam`，一個字都不能差。
5. Continue → Register。

## 2. App ID 打開 iCloud，勾這個容器

1. 下拉選單改回 **App IDs**，點 `org.domyweb.broccolicam`（名稱應該是花椰菜相機或 Broccoli Cam）。
2. Capabilities 清單往下找 **iCloud**，打勾。
3. 它旁邊會出現 Configure（或 Edit）按鈕，點下去，勾剛剛建的 `iCloud.org.domyweb.broccolicam`，按 Continue／Save。
4. 回到 App ID 頁面右上按 **Save**。跳出「會讓現有描述檔失效」的提示，按 Confirm。沒關係，下次編譯會自動重做一份。

## 3. 跟我說「iCloud 好了」

我會把 iCloud 權限檔加回專案（上一版的 `BroccoliCam.entitlements`，只放在 Release），推上去讓 GitHub 編一次 TestFlight。編得過就代表設定對了；編不過我會看錯誤訊息，通常是容器名字差一個字或第 2 步沒存。

## 手機這邊

裝新版之後：

- 花椰菜相機的素材頁點右上角，打開「成品另存一份」。預設是關的，關著時右上角寫「沒有另存」。
- 設定 › 你的名字 › iCloud › iCloud 雲碟：打開。
- 同一頁往下「同步到 iCloud 雲碟的 App」（或「使用 iCloud 雲碟的 App」）裡，花椰菜相機打開。
- App 的素材頁右上角雲朵會寫「已同步」或「上傳中」。寫「只在這支手機」就是 iCloud 雲碟沒開，或是第 1、2 步還沒生效。
- 第一次在「檔案」App 的 iCloud 雲碟裡看到「花椰菜相機」資料夾，可能要等幾分鐘。
