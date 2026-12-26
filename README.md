<p align="center">
  <img src="docs/images/readme/icon.png" width="160" alt="花椰菜相機的 App 圖示：取景框中間一棵大眼睛的花椰菜">
</p>

# 花椰菜相機（Broccoli-Cam）

花椰菜相機是給知識型、口播型新手創作者用的 iPhone 錄影 App。

打開就是前鏡頭和提詞，照著稿子唸，字會跟著你的聲音往下走。錄完按一下「一鍵整理」，停頓和講錯重講的地方會剪掉，聲音順便修好；要字幕就加字幕，最後一次匯出到照片。錄的影片和稿子留在你的手機裡，匯出的成品存進照片。

## 功能

### 錄影：照著稿子唸，字跟著你走

<p align="center">
  <img src="docs/images/readme/home.jpg" width="30%" alt="主畫面錄影中：提詞框在鏡頭正下方，唸過的字變綠，最下面一排是腳本、素材、錄影鍵、模式、設定">
  <img src="docs/images/readme/script.jpg" width="30%" alt="腳本預覽：兩條分段線把稿子切成三段，左下角寫著整篇大約要講多久">
  <img src="docs/images/readme/listener.jpg" width="30%" alt="有人聽：聆聽者占滿畫面，自己的畫面縮在右下角">
</p>
<p align="center"><sub>左起：主畫面、腳本裡的分段線、有人聽</sub></p>

- 跟讀：提詞框貼在前鏡頭下方。跟讀開著的時候（預設開），App 一邊錄一邊聽你唸到哪，字就捲到哪，唸過的字會換顏色。中間停下來喝口水，字會停在原地等你。跟丟了就按提詞框下面那顆波形鍵，也可以按「試捲」讓字照固定速度往下捲。
- 看多少字：在「模式」裡選全稿、提綱或不看。提綱用大字只放重點，行首有「・」或「- 」的列點排在一起，放不下就往下捲，打開「分段錄影」才會一點一張；沒有列點的行照原樣顯示；整篇都沒有列點，就每段只留第一句。
- 腳本：可以存很多篇稿子，新增、複製、拖曳排序，也能匯入 txt 和 md 檔。第一次打開，列表裡已經有一篇〈花椰菜相機怎麼用〉，照著唸一遍就走完錄影、檢查、整理、匯出。不知道怎麼開頭的話，新增一篇空白的，標題下面有四份範本（教一件事、推薦一樣東西、講一個看法、講自己的一件事），按一顆就把架構填進去，照著把底線換成自己的內容。新增後沒打字就返回，那篇空白的不會留在列表裡。
- 分段錄與接片：稿子裡單獨一行打 `---` 就是分段線，編輯頁鍵盤上方也有「插入分段」。設定裡的「分段錄影」預設關，整篇一鏡到底；打開之後一段一段錄，每段錄完選「重錄這段」「看這段」或「留用，下一段」，全部錄完自動接成一支，接的時候順便裁掉每段頭尾的空白。
- 構圖：頭像框或九宮格。頭像框跟著你坐近坐遠縮放，頭跑出框外時框線變紅（可以關）。把「顯示我的畫面」關掉，開錄後自己的畫面會淡掉，不會一直盯著自己看，臉跑出畫面才淡回來提醒你。
- 有人聽：鏡頭旁邊多一位聆聽者，你講話時會點頭、抬眉、歪頭、往前靠，像對著真人講。聆聽者有三位可以選，擺法有圓形頭像、頂部小窗、視訊通話、眼神條、完整取景、對位再開講六種。聆聽者是預先做好的短片，反應只看你的音量、在手機上算，不會錄進影片。
- 錄前檢查：按下錄影鍵，App 先花一秒看光線和背景聲音。臉太暗、背光、臉一邊暗、背景太吵，會跳一張小卡講怎麼改，選「照樣錄」或「我改一下」；沒問題就直接倒數。分段錄影只檢查第一段，設定的「錄影」裡可以關。怎麼判斷寫在 [docs/錄前檢查.md](docs/錄前檢查.md)。
- 錄前暖身：對著鏡頭會緊張的話，按主畫面的「暖身」，花半分鐘呼吸兩次、拉長音唸「啊咿嗚」、唸一句繞口令、對鏡頭笑一下，最後可以直接開始錄。只有按了才開始，不錄任何東西，設定的「錄影」裡可以關。寫在 [docs/錄前暖身.md](docs/錄前暖身.md)。

### 錄完：檢查、補錄、一鍵整理

<p align="center">
  <img src="docs/images/readme/finish.jpg" width="30%" alt="完成頁：一鍵整理之後，最上面一張卡寫這支收工了、剪掉停頓和重講 6 處、變短了 0:18，下面的剪輯列寫剪掉 6 處、少 0:18">
  <img src="docs/images/readme/cut.jpg" width="30%" alt="剪一剪：句子照時間排，剪掉的段落寫著開頭空白、重講、停頓，旁邊有救回鍵">
  <img src="docs/images/readme/sound.jpg" width="30%" alt="聲音面板：聲音優化開著，雜音已降低，音量原本偏小已拉高">
</p>
<p align="center"><sub>左起：完成頁、剪一剪、聲音面板</sub></p>

- 錄完檢查：每錄完一段，App 在背景把你講的聽一遍、跟稿子對，漏講的句子、講錯的數字、差一個字的地方會列出來，點一條就從那句前面開始播。現在不想處理就按小卡右上角的「先不處理」，會收成一列，點了再打開。不想要可以在設定關掉「錄完檢查」。
- 補錄：漏講的句子旁邊有「補錄」。補錄畫面用原稿的標點和換行寫出要唸的那一段，錄的時候字跟著聲音走，下面寫會接在哪兩句中間；錄好插回原位，後面的句子和剪法跟著往後挪。剪一剪頁最上面也會列出漏講的句子。漏講好幾處時按「一次補錄」，按一次錄影照順序唸完，App 會自己切開、各自插回原位；沒聽到的那句留在清單裡。手機不能做語音辨識時改成一處一處錄。
- 一鍵整理：在完成頁按一下，停頓和重講剪掉，聲音優化也一起做完。做完那一列變成「已整理」，按「復原」回到整理前。
- 剪一剪：句子和剪掉的段落照時間排成一張清單，剪掉的會寫原因（開頭空白、停頓、重講・留後面那次、結尾空白、自己剪的）。「一鍵剪」找的是開頭和結尾的空白、1.2 秒以上的停頓，還有照稿子錄時講錯又重講的那一次。每一句都能自己剪、再救回來，長按可以改字。原片不會動，匯出的時候才真的剪。
- 找口頭禪：剪一剪清單上面的「找口頭禪」會列出「嗯」「呃」「那個」「然後」「就是」，點字可以試聽，自己勾了才剪，字幕上的字也跟著拿掉。「那個」「然後」常常是正常講話，所以不會自動剪。系統辨識不一定會把「嗯」寫出來，沒列出來不代表沒講。
- 聲音優化：「一鍵優化聲音」先用系統的人聲降噪，再把整支的音量拉到 -16 LUFS 左右，峰值壓在 -1.5 dBFS 以下。按住「按住聽原音」可以比對，細調裡能關掉降噪、改降噪強度和音量。都在手機上處理，原本的聲音留著。

### 字幕

<p align="center">
  <img src="docs/images/readme/captions.jpg" width="30%" alt="校對頁：還有 1 句要確認，黃色的句子下面有拆開、併下句、隱藏、早 0.1、晚 0.1">
  <img src="docs/images/readme/caption-style.jpg" width="30%" alt="字幕樣式：影片上的字幕可以直接拖，下面有白字黑邊、白字黑底、黃字黑邊三種，重點字放大開著">
</p>
<p align="center"><sub>左起：校對字幕、挑字幕樣式</sub></p>

- 對字幕：在完成頁按「字幕」，App 辨識你講的話，對出每一句的時間。設定裡「字幕照我實際講的字」預設開，字照你實際講的，稿子只拿來對時間。iOS 26 的手機如果系統的新語音模型有台灣中文、而且已經裝好，會改用新模型在手機裡辨識；其他情況照舊。
- 校對：沒聽清楚的句子標成黃色，點一下聽聽看，字對了按確認，不對就直接改字。每一句可以拆開、併下句、隱藏、早晚各挪 0.1 秒，改錯了能復原。要一次確認好幾句，長按一句黃的，手指不放直接滑過去，滑過的黃句都會選起來。
- 重點字放大：每句字幕自動挑一個數字或常講到的詞，放大、換成綠色。挑錯了點那句自己換，或在樣式裡整個關掉。怎麼挑寫在 [docs/封面與重點字.md](docs/封面與重點字.md)。
- 樣式：白字黑邊、白字黑底、黃字黑邊。字幕可以直接在影片上拖到想放的地方，兩指撐開、捏小改大小，也能調字幕框的寬度。直式影片會標出 IG Reels、TikTok、YouTube Shorts 的按鈕和說明文字可能蓋住的範圍，字幕拖進去會跳提醒（範圍是看這三家的介面估的）。
- 輸出：字幕跟剪輯、聲音一起在匯出時燒進影片。完成頁另外可以產生 SRT 字幕檔，拿到剪映、CapCut 這類剪輯 App 用。字幕檔用校對過的字，時間照剪好的影片。

### 匯出與素材

<p align="center">
  <img src="docs/images/readme/export.jpg" width="30%" alt="匯出好了：1:26，成品已存到照片，原片留在 App 裡">
  <img src="docs/images/readme/materials.jpg" width="30%" alt="素材頁：三欄縮圖，可以切換全部、編輯中、成品">
</p>
<p align="center"><sub>左起：匯出好了、素材頁</sub></p>

- 匯出到照片：剪輯、聲音、字幕一次做進同一支影片，畫質只壓一次。匯出時有進度條、可以取消，手機太燙會先停下來問你。什麼都沒改的話，就直接把原片存進照片，不重壓。
- 匯出好了可以直接分享、存到「檔案」，或回去再改。
- 做封面：匯出好了按「做封面」，App 從成品挑三格臉清楚、眼睛張開的畫面，加一行大字標題（預設是稿子第一句），存一張跟影片一樣大的圖到照片。標題會放在 IG 個人頁裁成 3:4 之後還看得到的地方。原片一直留在 App 裡，完成頁也可以只存原片。
- 匯出的成品存進照片。想另外留一份，到素材頁右上角打開「成品另存一份」（預設關），會存到 iCloud 雲碟的「花椰菜相機」資料夾，換手機、用電腦都找得到，右上角看得到傳完了沒。手機沒開 iCloud 雲碟時，改存在「檔案」App 的「我的 iPhone › 花椰菜相機 › 成品」。
- 素材頁：做到一半的字幕專案（標「編輯中」）和另存的成品排成三欄縮圖，可以篩選、排序、收藏，照日期分區，最上面看得到用了多少空間。點「編輯中」的會打開完成頁，接著剪、對字幕、匯出。
- 丟掉的影片和段落會先放進「最近丟掉」，30 天後才真的刪；丟掉、取代這類動作做完，畫面上會跳一條「復原」。

### 成就貼紙

<p align="center">
  <img src="docs/images/readme/achievements.jpg" width="30%" alt="成就頁：拿到 6 / 12 張，錄影組的開錄了已經拿到，其他顯示進度百分比">
  <img src="docs/images/readme/settings.jpg" width="30%" alt="設定頁最上面是成就卡，拿到的貼紙排成一排">
</p>
<p align="center"><sub>左起：成就頁、設定頁最上面的成就卡</sub></p>

一共 12 張花椰菜貼紙，分錄影、剪輯、出片三組，像是錄完第一段、第一次用一鍵整理、存了 10 支成品、一口氣錄完超過 1 分鐘的一段。天數算的是有錄影的日子加起來，中間隔幾天都算。拿到的時候畫面上方會跳一條通知，設定頁最上面看得到拿過的貼紙，點一張看大圖。

### 遙控、收音和畫面

- 遙控：音量鍵和藍牙自拍遙控器可以開始、停止錄影（iOS 17.2 以上）。藍牙翻頁器、踏板和鍵盤可以控制提詞，預設方向鍵和 PageDown／PageUp 往下往上跳、空白鍵或 Enter 暫停和繼續、C 開關跟讀、M 切換逐段和逐行。設定的「藍牙控制」裡可以測試按鍵，換成你要的鍵。
- 收音：插上 USB-C 或 Lightning 麥克風、DJI Mic 的接收器、有線耳麥就自動改用。藍牙麥克風（包含 AirPods）要到設定打開才會用，一般藍牙麥只有電話音質。雙聲道的外接麥可以合成單聲道，也可以錄成立體聲。用手機麥克風時預設只收前方的聲音，iOS 18 以上還能消除風聲。
- 畫面：魔術棒鍵是一鍵優化，讀目前的畫面去調曝光、色溫、對比、降噪、銳利這些，每一項都能自己拉，按住可以比對原本的樣子；柔膚要自己拉。防抖有關、標準、加強三檔。
- 格式：前鏡頭錄 720p、1080p 或 4K，30 或 60 FPS，只列這支手機前鏡頭有的。720p 檔案小，舊手機或空間不夠時選它，加字幕、一鍵整理、匯出都照 720p 原尺寸，不會被放大。預設 1080p。

## 基本流程：第一次打開到匯出一支影片

1. 打開 App，看完說明按「繼續」，允許相機和麥克風。
2. 主畫面的提詞框已經放好〈花椰菜相機怎麼用〉。App 會問語音辨識的權限，允許之後字才會跟著你的聲音走。
3. 按下面中間的紅色錄影鍵，App 先看一下光線和聲音，沒問題就倒數（預設 3 秒），倒數完照著稿子唸。唸錯不用重來，把那句再唸一次就好。
4. 唸完再按一次紅色鍵，進到完成頁。App 會把剛剛錄的聽一遍，漏講和數字講錯的地方列出來，漏講的句子可以當場補錄。
5. 按「一鍵整理」，停頓和重講剪掉，聲音也修好。想看剪了哪裡，點「剪輯」那一列。
6. 要字幕就按「字幕」，在校對頁確認黃色的句子、調好樣式，再按「校對好了，回去匯出」。
7. 按「匯出到照片」，第一次會問照片的權限。存好之後可以直接分享。
8. 之後要錄自己的內容，按左下角的「腳本」把稿子貼進去。做到一半的影片在「素材」，匯出的在照片裡。

## 隱私

- 錄的影片、稿子、字幕專案和設定都存在這支手機的 App 資料夾裡。你打開「成品另存一份」的話，匯出的成品會存一份到你自己的 iCloud 雲碟，那是你的空間，我看不到。花椰菜相機沒有帳號，不追蹤你，也沒有放任何第三方 SDK（分析、廣告、當機回報都沒有）。
- 存進照片只要「加入照片」的權限，App 看不到你相簿裡原本的照片。
- 跟讀、錄完檢查、一鍵整理、剪一剪、字幕要聽懂你講了什麼，用的是 Apple 內建的語音辨識，語言固定是台灣中文（zh-TW）。每次開始辨識前，App 會先問系統這支手機能不能在裝置上辨識中文：能，就指定只在手機上辨識，聲音不會離開手機；不能，聲音會送到 Apple 的伺服器辨識。能不能在裝置上辨識是系統決定的，跟機型、iOS 版本、有沒有下載中文聽寫資料有關。
- 會送到 Apple 的時候畫面上有寫：錄影中有一行「聲音送 Apple 辨識中」，剪一剪和校對字幕的頁面寫著「聲音會送到 Apple 辨識」。辨識出來的字只存在手機裡的字幕專案。
- 設定裡的「支援對話」可以寫訊息給我。按傳送時，你寫的字、附的圖，還有 App 版本、iOS 版本、機型代號和語言會送到我的網站 domyweb.org，文字會交給 Anthropic 的 Claude 自動分類。送出過之後，打開 App 會查一次有沒有新回覆。沒送出過訊息，就不會連到我的網站。
- 打開 App 時，一天最多向 App Store 查一次有沒有新版本，不帶你的任何資料。不想查就到設定關掉「產品更新」。

## 需求

- iPhone，iOS 17 以上。只做 iPhone 版。
- 介面只有直式。手機橫著架可以錄 16:9，要先到設定打開「手機橫放時錄橫式影片」（預設關）。
- 介面只有繁體中文，語音辨識用台灣中文。
- 有些功能要新一點的系統：音量鍵和藍牙自拍遙控器當快門要 iOS 17.2，消除風聲要 iOS 18，AirPods 高品質收音要 iOS 26。聲音優化的降噪在 iOS 18 以上用高品質的人聲模型，iOS 17 用標準模型。

## 下載

App Store 準備上架中，上架後補連結。

## 開發

### 產生專案、編譯

專案用 XcodeGen 產生，`.xcodeproj` 和 `BroccoliCam/Info.plist` 都不進版控，從 `project.yml` 產生。需要一台 Mac 和有 iOS 26 SDK 的 Xcode：程式裡用到 iOS 26 才有的 API，執行時用 `#available` 判斷，最低還是支援 iOS 17。

```sh
brew install xcodegen
xcodegen generate
open BroccoliCam.xcodeproj
```

- Scheme 是 `BroccoliCam`，Bundle ID 是 `org.domyweb.broccolicam`，簽章用自動簽章。要裝到自己的手機，在 Xcode 的 Signing 選你自己的 Team。
- 版本號在 `project.yml` 的 `MARKETING_VERSION`；build 號由 CI 帶 GitHub Actions 的 run number。
- 沒有 Mac 也能開發：push 上去讓 GitHub Actions 編譯、跑測試、截圖（見下面的 CI）。

### 資料夾結構

```
BroccoliCam/
  App/                   進入點（BroccoliCamApp.swift）、權限說明頁
  Camera/                相機 session、逐格處理與寫檔、畫面優化濾鏡、Metal 預覽、收音路由與格式轉換
  Services/              錄影流程、提詞、臉部偵測、跟讀、錄完檢查、補錄、字幕（辨識、對時、燒錄）、
                         接片、剪一剪、匯出、素材、成就、聆聽者播放、模擬器示範專案
  Services/Audio/        聲音優化：降噪、響度量測、限幅、處理好的聲音快取
  Models/                設定、腳本與分段、對時與斷句、剪法與一鍵剪、匯出計畫、補錄插入、預設腳本
  Views/                 SwiftUI 畫面：主畫面、提詞、拍攝模式選單、完成頁、剪一剪、聲音面板、
                         校對頁、匯出頁、設定等
  Views/Achievements/    成就的通知條、貼紙詳情、設定頁的成就卡
  Views/Materials/       素材頁背後的資料：字幕專案、成品、收藏、縮圖快取
  Resources/Companion/   聆聽者短片：三位，每位一張定格圖和八支短片
  Assets.xcassets/       App 圖示、12 張成就貼紙
  PrivacyInfo.xcprivacy  隱私清單
BroccoliCamTests/        單元測試
BroccoliCamUITests/      畫面截圖測試（XCUITest）
docs/                    文件，見下面的「文件索引」
tools/                   聆聽者短片的轉檔、剪頭、接縫檢查（Python）
project.yml              XcodeGen 專案定義
.github/workflows/       CI
```

### 示範模式

模擬器沒有鏡頭，也沒有中文語音辨識，所以模擬器版多了示範模式：啟動參數 `-debugDemoProject <模式>` 會現做一支 1:44 的示範影片和字幕專案，直接打開指定的畫面。這段程式包在 `#if targetEnvironment(simulator)` 裡，真機版編不進去，寫在 `BroccoliCam/Services/DemoProject.swift`。

| 模式 | 打開什麼 |
|---|---|
| `cut` | 剪一剪頁。一鍵剪剛好剪 6 處，1:44 → 1:26 |
| `finish` | 完成頁，當成剛錄完的那一支，可以一鍵整理、開聲音面板、加字幕、匯出 |
| `home` | 相機主畫面，不等相機權限，預覽是黑的 |
| `materials` | 素材頁，先做好一支示範專案和一支成品 |
| `achievements` | 成就頁，先記幾次錄影、剪一剪和字幕 |
| `patch` | 補錄畫面，當成整篇使用說明都漏講，看字最多的時候按鈕還在不在 |
| `patches` | 一次補三處的補錄畫面，加 `-debugFakePatch YES` 假裝錄得起來、自動分好段。`-debugFakePatchMiss 2` 是第 2 處沒聽到，`all` 全部沒聽到，`fail` 辨識失敗，`off` 一開始就不能辨識（一處一處錄）。`-debugPatchCount 8` 改成八處 |
| `misses` | 完成頁的檢查小卡，當成漏講五處，看每一處能不能補錄 |
| `resume` | 主畫面，當成上次編輯到一半 App 就被關掉，提示條有「接著編輯」 |
| `settings` | 設定頁，跟 `achievements` 一樣先記幾次，最上面的成就卡才有貼紙 |
| `paywall` | 付費頁 |
| `pass` | 設定裡的「後製全開」內頁 |

示範影片的「人聲」是 220 Hz 的音加上底噪，降噪和音量在示範影片上只能證明程式跑得通，好不好聽不算數。其他模擬器用的啟動參數：

| 啟動參數 | 做什麼 |
|---|---|
| `-debugPhotoResult ok`（或 `denied`） | 存照片用假結果：ok 當成存好了，denied 當成沒權限，不碰照片圖庫 |
| `-debugSoundHold YES` | 當成一直按著「按住聽原音」，截圖用 |
| `-debugFakeCaptions mixed` | 假的辨識結果，其他情境看 `FakeCaptionRecognizer` 的註解 |
| `-debugFakeFace in`（或 `out`、`none`） | 假裝有臉、臉跑出去、沒有臉 |
| `-debugPrecheck backlight,noisy` | 錄前檢查當成量到這幾項（可寫 backlight、dark、uneven、noisy，逗號隔開；none 是都沒問題），按錄影鍵就跳小卡 |
| `-debugPass usedUp` | 免費額度用到哪裡：`fresh`（預設）、`one`、`last`（剩一支）、`usedUp`、`usedUpNoCuts`、`owned`。只有 Debug 的模擬器版有用 |
| `-debugPurchase cancelled` | 按買斷的結果：`success`（預設）、`pending`、`cancelled`、`failed`、`unclear`、`noProduct`。只有 Debug 的模擬器版有用，不連 App Store |
| `-recordWarmup <false/>` | 把「錄前暖身」關掉，主畫面沒有暖身鈕（截圖測試用來確認關掉就不出現） |

在 Xcode 裡加在 Scheme 的 Run › Arguments，或用指令開：

```sh
xcrun simctl launch booted org.domyweb.broccolicam -debugDemoProject finish
```

### 測試與截圖測試

`project.yml` 的 scheme 裡，兩個測試 target 只勾了 test，`build` 和 `archive` 不會編到它們。

- `BroccoliCamTests`：單元測試，包含剪法的時間換算、一鍵剪、照剪法接影片、匯出管線、聲音處理、補錄插入、素材頁、成就、聆聽者播放、錄前檢查的門檻、錄前暖身的步驟和秒數。
- `BroccoliCamUITests`：用示範模式打開剪一剪、完成頁、匯出頁、聲音面板、主畫面、錄前檢查的小卡、錄前暖身、素材頁、成就頁、設定頁，一般字級和放大字級各截一次，每一步的截圖存在 xcresult。另有一條回歸測試從完成頁一路走到匯出。

```sh
xcodebuild test -project BroccoliCam.xcodeproj -scheme BroccoliCam \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  -resultBundlePath TestResults.xcresult
xcrun xcresulttool export attachments --path TestResults.xcresult --output-path shots
```

模擬器名稱換成你裝了的。CI 跑完的截圖可以直接下載：`gh run download <run id> -n screenshots -D <資料夾>`。

### CI 與 TestFlight

兩個 workflow 都在 GitHub Actions 的 macOS runner 上跑，用最新的正式版 Xcode，先 `xcodegen generate` 再編。

- `.github/workflows/ios-check.yml`，Actions 裡叫「編譯檢查（分支）」：push 到檔案裡列的開發分支（目前是 round14-edit-audio、uiux-revamp、round14-combined、redesign-1212、redesign-1213、game-ux-1220、features-1222、support-ai-notice、ux-1222），或在 Actions 頁手動跑。編模擬器版和真機版 Release，在模擬器跑單元測試和畫面截圖測試，截圖上傳成 artifact `screenshots`，編譯紀錄是 `build-logs`。Swift 警告只要有一條就算失敗。不簽章、不上傳。
- `.github/workflows/ios.yml`，Actions 裡叫「iOS」：push 到 `main`、在 Actions 頁手動跑，或任何分支 push 時最新那筆 commit 訊息含 `[testflight]`，才會跑。先不簽章編一次，再用 App Store Connect API 金鑰自動簽章、封存，上傳到 TestFlight。

發 TestFlight 的步驟：

1. 第一次先在 App Store Connect 建好 Bundle ID 為 `org.domyweb.broccolicam` 的 App，再到 repo 設定四個 secrets：

   | Secret | 內容 |
   |---|---|
   | `ASC_KEY_ID` | App Store Connect API 金鑰的 Key ID |
   | `ASC_ISSUER_ID` | Issuer ID |
   | `ASC_KEY_P8` | `.p8` 檔案的內容，原文或 base64 都可以 |
   | `APPLE_TEAM_ID` | Apple Developer 的 Team ID |

   API 金鑰要有 Admin 或 App Manager 權限，自動簽章要能管憑證和描述檔。四個沒設齊的話，上傳那一步會略過，只做編譯。
2. 觸發：push 到 `main`；或 `gh workflow run ios.yml --ref <分支>`；或在 commit 訊息加上 `[testflight]` 再 push。
3. 等上傳跑完再 push 同一條分支。`ios.yml` 設了 `cancel-in-progress`，同一條分支有新的 push，還在跑的那次會被取消。

每一步的畫面和常見錯誤寫在 [docs/TestFlight上架步驟.md](docs/TestFlight上架步驟.md)。

### 回報真機問題

模擬器沒有相機，相機、收音、語音辨識都要在真機上驗。主畫面長按麥克風圖示 1 秒，或到設定的「進階」打開「顯示除錯資訊」，按「複製」把內容貼出來，裡面有機型、錄影格式、音訊路由、臉部偵測、手機溫度和最近的紀錄。每一輪改了什麼、哪些還沒在真機驗過，記在 [docs/開發紀錄.md](docs/開發紀錄.md)。

## 文件索引

| 檔案 | 內容 |
|---|---|
| [docs/開發紀錄.md](docs/開發紀錄.md) | 每一輪改了什麼、怎麼驗的、待真機確認的清單，原本是這份 README |
| [docs/spec-v1.1.html](docs/spec-v1.1.html) | 產品規格 v1.1 |
| [docs/1.0上架準備.md](docs/1.0上架準備.md) | 1.0 送審前的改動：版本號、隱私清單，還有語音辨識什麼時候會送到 Apple |
| [docs/TestFlight上架步驟.md](docs/TestFlight上架步驟.md) | 第一次發 TestFlight：註冊 Bundle ID、建 App、API 金鑰、GitHub secrets、常見錯誤 |
| [docs/錄前檢查.md](docs/錄前檢查.md) | 錄前檢查怎麼判斷、門檻、小卡的字、怎麼關、真機要測什麼 |
| [docs/錄前暖身.md](docs/錄前暖身.md) | 錄前暖身的步驟和秒數、繞口令清單、怎麼關、真機要測什麼 |
| [docs/預設腳本草稿.md](docs/預設腳本草稿.md) | 〈花椰菜相機怎麼用〉的內文，每一句對應 App 裡的哪個功能 |
| [docs/字幕燒入方案.md](docs/字幕燒入方案.md) | 字幕燒進影片的技術方案和分期 |
| [docs/效能審查-2026-11-26.md](docs/效能審查-2026-11-26.md) | 效能審查：哪裡會讓手機發熱、耗電、卡頓 |
| [docs/需求缺口與功能規劃.md](docs/需求缺口與功能規劃.md) | 第一輪之後，客群還沒被滿足的需求和接著該做的功能 |
| [docs/第七輪計畫.md](docs/第七輪計畫.md)、[第十輪計畫.md](docs/第十輪計畫.md)、[第十四輪計畫.md](docs/第十四輪計畫.md) | 這幾輪動工前的計畫 |
| [docs/聆聽者短片分鏡.md](docs/聆聽者短片分鏡.md) | 聆聽者短片的規格、檔名、提示詞和驗收方式 |
| [docs/聆聽者短片v2計畫.md](docs/聆聽者短片v2計畫.md) | 聆聽者短片第二版的產製計畫 |
| [docs/qc-0012/提綱長這樣.html](docs/qc-0012/提綱長這樣.html) | 提綱模式的示意頁 |
| `docs/聆聽者定格圖/`、`docs/聆聽者短片/` | 聆聽者的定格圖和短片的抽格圖 |
| [docs/icon/app-icon.svg](docs/icon/app-icon.svg) | 現在的 App 圖示向量檔（`docs/app-icon.svg` 是舊版） |
| `docs/images/readme/` | 這份 README 用的截圖 |
| [OVERNIGHT.md](OVERNIGHT.md) | 2026-11-26 一次夜間作業的報告 |

## 授權

repo 裡沒有 LICENSE 檔，尚未指定授權。
