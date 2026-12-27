# 支援對話（SupportChat）

使用者在 app 的設定頁點「支援對話」，寫意見、附一張截圖給多米。多米在官網後台 `/admin/support/` 回覆，回覆出現在同一頁。

一件問題一張工單。點進去先看到「我的回報」清單：最上面「回報新問題」，下面分「處理中」「已處理」兩區。點一張進那張的對話，按「回報新問題」開一個空的對話頁，送出第一則時官網才開那張工單。

這包由豆鍵、Expertake 等幾款 app 共用，每款各有一份複本。改了其中一份，其他 app 要跟著同步。

這個資料夾自成一包，不用 app 自己的型別。app 代號、官網網址、顏色、字型都由外面傳進來，所以可以整個資料夾複製到別款 app。

API 契約在官網 repo 的 `docs/支援對話-API.md`。

## 檔案

| 檔案 | 內容 |
|---|---|
| `SupportChatConfig.swift` | 設定（app 代號、網址、顯示名）、顏色字型、間距、畫面上的字 |
| `SupportChatDevice.swift` | 裝置代碼（Keychain）、裝置資訊 |
| `SupportChatModels.swift` | 訊息、工單、錯誤、時間的解析與顯示 |
| `SupportChatClient.swift` | 五支 API：送訊息、撈某張的訊息、工單清單、查未讀、讀附圖 |
| `SupportChatRequests.swift` | 組請求：網址、標頭、JSON、multipart |
| `SupportChatThread.swift` | 對話狀態（合併、重送、分日期）、未讀數、附圖快取 |
| `SupportChatConsent.swift` | 送出前的同意：記住同意過哪一版說明、決定要不要先問 |
| `SupportChatConsentView.swift` | 送出前的說明頁 |
| `SupportChatImages.swift` | 選圖壓成 JPEG、縮圖、帶代碼讀圖、全螢幕看圖 |
| `SupportChatRows.swift` | 泡泡、訊息列 |
| `SupportChatInputBar.swift` | 輸入列 |
| `SupportChatDraftBox.swift` | 打到一半的字：每張工單各存一份 |
| `SupportChatListView.swift` | 「我的回報」清單頁、清單的一列 |
| `SupportChatView.swift` | 一張工單的對話頁 |

## 幾個規則

- 裝置代碼第一次送訊息時才產生，存在 Keychain（`kSecAttrAccessibleAfterFirstUnlock`，不同步到 iCloud，不放 App Group）。還沒送過訊息的人，撈清單、撈訊息、查未讀都不連網。
- 送出前要先同意文字會交給 AI（App Store 準則 5.1.2(i)）。第一次按傳送時跳出說明頁，按「同意並送出」才送。按「先不要」或往下滑關掉，就不產生代碼、不連網，字和圖留在輸入列。以前送過訊息、沒看過說明的人也會問一次。
- 同意存在 `UserDefaults.standard`，鍵是 `supportChat.aiConsent.<app 代號>`，值是說明的版本。說明的意思改了，把 `SupportChatConsent.currentVersion` 加 1，每個人下次送出或重送前會再問一次。只改錯字不用加。
- `SupportChatClient.send` 自己也會查同意，沒同意就丟 `needsConsent`。新增別的送出入口時，先過 `SupportChatSendGate`。
- 一個代碼可以開好幾張工單。工單清單每次都向官網撈，app 不另外存。
- 開新工單：送第一則時不帶 `conversation_id`，官網回的 `conversation.id` 就是新的那張，之後在這頁送、撈都帶它。第一則還沒送成功前，傳送鈕按不下去，免得多開一張。
- 第一則沒送出去，點一下重送，一樣不帶 `conversation_id`、用同一個 `client_id`，官網認得出來，不會多開一張。
- 同一個代碼 24 小時最多開 5 張。超過時官網回 429，`message` 是寫好的中文，直接顯示在對話頁上面。
- 送出時帶 app 版本、build、iOS 版本、機型代號、語言，沒有別的。
- 每則訊息帶一個 `client_id`（UUID），沒送出去時點一下重送，用的是同一個。
- 打到一半的字、沒送出去的那幾則的字，存在 `UserDefaults.standard`，鍵是 `supportChat.draft.<app 代號>.<工單 id，新的一張是 new>`。下次打開同一張會放回輸入框，送成功就清掉。附的圖不存。
- 撈訊息的 `after` 帶上一次「撈到」的最後一則的 `created_at` 原字串，不用自己送出去拿回來的那則。
- 撈某張的訊息時，官網把那一張記成讀過，所以只在對話頁打開時撈。清單頁每次出現（包括從對話頁返回）撈一次清單，開著時每 10 秒重撈，也可以往下拉。
- 對話頁開著時每 3 秒撈一次（安靜 5 分鐘後 10 秒、撈失敗後 15 秒），離開畫面或 app 不在前景就停。
- 清單分區照官網的 `status`：`open`、`answered` 放「處理中」，`resolved` 放「已處理」。認不得的值當成處理中。
- 未讀數存在 `UserDefaults.standard`，鍵是 `supportChat.unread.<app 代號>`，是所有工單加起來的。App 回到前景時用 `/api/support/unread/` 的總數更新，清單頁撈到清單時用各張加起來更新。

## 搬到別款 app

1. 把整個 `SupportChat/` 資料夾複製到那款 app 的 App 原始碼資料夾。只放主 app 的 target，不要放進小工具、鍵盤這類擴充。
2. 在那款 app 寫一個像豆鍵 `App/SupportChatSetup.swift` 的檔，要改的是這幾行：
   - `SupportChatConfig` 的 `appSlug`（例如 `qieji`）、`baseURL`（`https://domyweb.org`）、`appName`。
   - `SupportChatStyle` 的顏色和字型，從那款 app 自己的設計代號接。
3. 設定頁「支援」區放一列，點了推進 `SupportChatListView(config:style:onChatVisible:)`。未讀數用 `@AppStorage(SupportChatUnread.storageKey(appSlug:))` 讀，有數字就顯示 `SupportChatText.unreadBadge(_:)`。
   - `onChatVisible` 在對話頁出現時給 `true`、離開時給 `false`。那款 app 有自己畫的浮動分頁列的話，用它把分頁列藏起來，因為對話頁最下面是輸入列。清單頁本身不藏，底部留空的做法照那款 app 其他推進來的頁（豆鍵是 `.tabBarClearance()`）。
4. App 打開、回到前景時呼叫 `SupportChatUnread.refresh(config:)`。
5. 那款 app 的 `PrivacyInfo.xcprivacy` 照豆鍵 `App/PrivacyInfo.xcprivacy` 補上收集的資料類型，App Store Connect 的隱私問卷也要跟著改。隱私權政策要寫到文字會交給 Anthropic 的 Claude 分類。
6. 用 XcodeGen 的話，在 `project.yml` 把 `SupportChat/README.md` 排除，不然會被當成資源放進 app。

## 官網那邊

- app 代號要在官網 `src/lib/support-apps.ts` 的 `SUPPORT_APPS` 白名單裡。現在有 `qieji`、`doujian`、`suanrizi`、`rencan`；新的 app 加一行再部署，資料表不用改。
- 不在白名單的代號，官網回 422 `unknown_app`。
