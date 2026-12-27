# 更新提示（UpdateNotice）

App Store 上有新版本時，首頁跳一張可以關掉的卡片，按「前往 App Store」會開那款 app 的頁面。使用者更新完第一次打開，顯示「新功能」頁。設定頁有一個「產品更新」開關。

這個資料夾自成一包，不用 app 自己的型別。bundle id、國家、新功能文字、顏色、字型都由外面傳進來，所以可以整個資料夾複製到別款 app。

## 檔案

| 檔案 | 內容 |
|---|---|
| `UpdateNoticeConfig.swift` | 設定、顏色字型、間距、畫面上的字 |
| `UpdateNoticeVersion.swift` | 版本號比較 |
| `UpdateNoticeLookup.swift` | iTunes Lookup API：組網址、讀回應、連網 |
| `UpdateNoticeLogic.swift` | UserDefaults 的紀錄；什麼時候查、什麼時候提示 |
| `UpdateNoticeBuild.swift` | 是不是測試版 |
| `UpdateNoticeCenter.swift` | 現在等著顯示什麼，測試開關的動作 |
| `UpdateNoticeViews.swift` | 卡片、新功能頁 |
| `UpdateNoticeHost.swift` | 掛在首頁和設定頁的 modifier、設定頁那一列、測試開關那一區 |

## 每次發版要改的

1. 升版本號。
2. 有想跟使用者說的，在 app 的新功能文字檔加這一版（Expertake 是 `App/WhatsNew.swift`）。沒寫就不顯示新功能頁。

## 幾個規則

- 只在 app 啟動時查，一天最多一次，照手機時區的日曆日算。連網前就先記日期，失敗也算查過，當天不再試。
- 查詢網址只帶 bundle id 和國家，連的是 `itunes.apple.com`。
- 查到的版本會存起來。使用者那天一直在錄影、沒看到卡片，重開 app 不用再查也會提示。
- 同一個版本只提示一次。按「前往 App Store」「之後再說」或右上角的叉叉，都算看過。
- 卡片或新功能頁被 `canShow` 變 `false` 收掉，不算看過，之後再顯示。
- 兩種都等著時，先顯示新功能頁，關掉再顯示新版本。
- 「產品更新」關掉後不連網，也不跳新版本。新功能頁不連網，照常顯示。
- 沒有「上次打開的版本」紀錄時，問 `isExistingUser`：以前用過就當成剛更新完，沒用過就當成全新安裝，不顯示新功能頁。
- 版本號有任何一段不是數字就不比，也不提示。
- 查詢的經過記在系統 log，在 Mac 的「系統監視程式」用 `UpdateNotice` 搜得到。

## 測試開關

設定頁最下面的「更新提示測試」，只有 Debug 和 TestFlight 看得到。「模擬有新版本」和「模擬剛更新完」直接蓋在設定頁上，不寫進紀錄，所以關掉後重開不會再跳，以後真的有新版本也照樣會提示。「清除更新提示紀錄」清掉查詢日期、提示過的版本和上次打開的版本，「產品更新」開關不動；清完重開 app 就會再查一次。

判斷 TestFlight 用 StoreKit 2 的 `AppTransaction.shared`，`environment` 是 `.sandbox` 就是測試版。沒用 `appStoreReceiptURL`，因為它在 iOS 18 標成停用，哪天把最低版本拉到 18 就會多一條警告。`AppTransaction` 只在設定頁打開時問，app 開一次只問一次，問不到就當正式版。

App Store 審查時跑的也是 sandbox，審查員看得到這一區。Expertake 在設定頁用 `#if DEBUG` 包起來，TestFlight 和審查都不顯示；要在 TestFlight 測，先把那個條件拿掉。

## 搬到別款 app

1. 把整個 `UpdateNotice/` 資料夾複製過去，只放主 app 的 target。最低版本要 iOS 17。
2. 寫一個像 Expertake `App/UpdateNoticeSetup.swift` 的檔，要改的是這幾個地方：
   - `UpdateNoticeConfig` 的 `bundleID`、`appName`，國家不是台灣才改 `country`。
   - `isExistingUser`：那款 app 第一次打開就會留下的東西。要在這次啟動寫入任何資料之前讀好；判斷不了就回 `false`，這樣加進模組的那一版不會顯示新功能頁。
   - `UpdateNoticeStyle` 的顏色和字型。
3. 複製 `App/WhatsNew.swift`，把內容清空。
4. App 啟動時呼叫 `center.launch()`，它馬上回來，不擋畫面。單元測試和 UI 測試時不要呼叫，免得連網。
5. 首頁最外層掛 `UpdateNoticeHost(center:style:canShow:onCover:)`，`canShow` 只在首頁沒事的時候給 `true`。首頁有實體鍵、藍牙鍵這類看不到的操作時才要傳 `onCover`，新功能頁蓋滿畫面時把它們停掉。
6. 設定頁放 `UpdateNoticeToggleRow(center:)`，Form 最下面放 `UpdateNoticeTestSection(center:)`，最外層掛 `UpdateNoticeTestHost(center:style:)`。
7. `PrivacyInfo.xcprivacy` 要有 UserDefaults 的 `CA92.1`。隱私權政策如果寫了「不連網」，要補上這一項。
8. 用 XcodeGen 的話，在 `project.yml` 把 `UpdateNotice/README.md` 排除，不然會被當成資源放進 app。
