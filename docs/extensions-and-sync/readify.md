# 與 Readify 互通閱讀進度（設計）

使用者選擇的做法（2026-11-29）：**只改 Bookmania**，另外讀寫 Readify 資料夾裡的 `sync_state.json`；兩邊都有的書互通已讀、進度、漫畫頁數，文字書的位置是近似值。Readify 上傳時不檢查別人是否剛改過，多一個寫入者會提高互相覆蓋的機會。

依據是 Readify 存放庫（`N09527/Readify`，提交 `1bf2046`）的 Android 程式：`sync/CloudSyncManager.kt`、`sync/WebDavClient.kt`、`data/AppRepository.kt`、`parser/BookParser.kt`、`ui/ReaderScreen.kt`、`ui/VisualReaderScreen.kt`。以下標【已查證】的是從這些程式讀到的；Readify 的 iOS 版沒有逐行核對。

## 1. Readify 的同步檔【已查證】

- 位置：`<伺服器網址>/<Readify 資料夾>/sync_state.json`，資料夾預設 `Readify`（`WebDavConfig.remoteFolder`）。
- 內容：`schemaVersion`（1）、`updatedAtMs`、`books`、`bookmarks`、`deletedBookmarkIds`、`settingsUpdatedAtMs`、`settings`。
- 每台裝置同步時：下載整份、和自己的資料合併、**重新產生整份後上傳**（PUT，不帶 `If-Match`）。它只寫出自己認得的欄位，別的欄位下次就消失。
- `books` 的一筆：`id`（UUID）、`title`、`author`、`format`（`TXT`、`EPUB`、`PDF`、`CBZ`、`CBR`、`ZIP`、`MOBI`、`AZW3`）、`contentType`（`TEXT`、`COMIC`、`PDF`）、`ext`、`remoteFileName`、`tags`、`lastChapterIndex`、`lastCharOffset`、`lastPageIndex`、`lastReadTime`（毫秒）、`addedTime`、`sourceFileName`（匯入時的檔名）、`fileSizeBytes`、`contentHash`、`readingProgress`（0～1）、`isRead`、`hasStartedReading`。
- 合併：同一本書（先比 `id`，再比 `contentHash`，再比「`sourceFileName` 不分大小寫＋`fileSizeBytes`」）的進度欄位整筆取 `lastReadTime` 較新的一邊。
- `contentHash`：SHA-256（檔案長度的十進位字串、前 64 KiB、最後至多 64 KiB 依序餵入），十六進位取前 24 字。
- 文字書的進度：`lastChapterIndex` 是 Readify 章節清單的索引（EPUB 是 spine 裡**抽得出文字**的項目，空白的跳過）；`lastCharOffset` 是頁首在該章純文字裡的字元位置；`readingProgress` 是全書以字數加權的比例（算到目前頁的結尾）。
- 漫畫：`lastPageIndex` 從 0 起算。
- 標成已讀：`isRead` true、`readingProgress` 1；標成未讀：全部歸零、`hasStartedReading` false。兩者都把 `lastReadTime` 設成當下。

## 2. Bookmania 這邊

### 2.1 範圍

- 只有**書櫃中本機來源作品**的書檔參與，格式是 EPUB、MOBI、AZW3、CBZ、ZIP（兩邊都支援的）。圖片資料夾、線上作品不參與。
- 只更新**兩邊都有**的書：不在 Readify 新增書、不刪除、不改書名、作者、標籤、書籤、設定；Bookmania 也不因此新增作品或章節。
- 預設關閉。開啟方式：WebDAV 同步畫面的「Readify」段落，填 Readify 資料夾（相對於 Bookmania 的伺服器網址，預設 `Readify`）。帳號密碼沿用 Bookmania 的 WebDAV 帳號。

### 2.2 認書

依 Readify 的順序（`id` 對不上，因為 Bookmania 沒有 Readify 的 id）：

1. `contentHash` 等於 Bookmania 書檔用同樣算法算出的指紋。只對大小等於某筆 `fileSizeBytes` 的檔案計算（長度是指紋的一部分）。
2. 檔名（不分大小寫）等於 `sourceFileName`，而且大小等於 `fileSizeBytes`。

一筆紀錄最多對到一個書檔，反之亦然；Readify 裡有重複的書時，`lastReadTime` 較新的那筆優先。

### 2.3 誰的進度較新

對到的每一對，記住上次交換後的狀態（Readify 的 `lastReadTime`，和 Bookmania 那一章的已讀、頁數、位置）。下次：

- 只有 Readify 變了 → 套用到 Bookmania。
- 只有 Bookmania 變了 → 寫進 Readify。
- 兩邊都變了，或第一次對到 → 比時間：Readify 是 `lastReadTime`；Bookmania 是那一章的閱讀記錄時間（這次有變的話），否則是這次同步的時間。較新的一邊為準。

寫進 Readify 的 `lastReadTime` 是 Bookmania 的閱讀記錄時間，但至少比原值大 1 毫秒，讓 Readify 下次合併時採用它。

### 2.4 換算

| | Readify → Bookmania | Bookmania → Readify |
|---|---|---|
| 已讀 | `isRead` | 章節的已讀 |
| 漫畫（CBZ、ZIP；Readify 標為漫畫的 EPUB） | 頁數＝`lastPageIndex` | `lastPageIndex`＝頁數；`readingProgress`＝（頁數＋1）÷ 總頁數 |
| 文字 EPUB | 章：Readify 第 `lastChapterIndex` 個有文字的 spine 項目；章內比例：由 `readingProgress` 和 Bookmania 自己的字數算出，限制在這一章之內 | `lastChapterIndex`：位置所在 spine 項目在「有文字的項目」中的順序；`lastCharOffset`：章內比例 × 這一章的字數；`readingProgress`：全書比例 |
| MOBI、AZW3 | 只用 `readingProgress` 換成全書比例的位置（兩邊切章的方式不同） | 只寫 `readingProgress`，`lastChapterIndex`、`lastCharOffset` 不動 |
| 未讀 | 已讀取消、頁數 0、位置清除 | 照 Readify 的「標成未讀」歸零 |
| 閱讀記錄 | 加一筆時間為 `lastReadTime` 的記錄 | — |

【推論】文字位置的誤差：Bookmania 的字數不含空白，Readify 的字元位置含換行與空白，所以換算後大約落在同一頁或相鄰幾頁；中文書的誤差較小。打開時 Bookmania 依比例找位置（沒有文字片段可比對）。

【推論】漫畫頁序：兩邊都依壓縮檔內的檔名排序，沒有在兩個 App 上實際核對過。

### 2.5 寫回

- 只改對到的紀錄裡上表的欄位，其他欄位與其他紀錄原樣保留（包括 Bookmania 不認得的欄位），並更新最上層的 `updatedAtMs`。
- 上傳時帶 `If-Match`（下載時伺服器給的 ETag）。伺服器回 412 表示 Readify 剛好寫入，重新下載再做一次（最多 3 次）。伺服器沒有給 ETag 時，和 Readify 一樣直接覆寫。
- 先寫 Readify，成功後才改 Bookmania 自己的資料。
- 沒有 `sync_state.json`、格式不是 `schemaVersion` 1、或內容不是 JSON：什麼都不寫，在同步畫面顯示原因。

### 2.6 時機

和 Bookmania 自己的 WebDAV 同步一起：書櫃同步之後處理全部作品；開始閱讀前（在等待上限之內）與離開閱讀後處理那一部作品。

## 3. 測試

- 兩個平台的核心各自測試同一組檔案（`core/sync/src/test/resources/fixtures/readify`）：解析與保留欄位、指紋、認書、新舊判斷、換算、412 重試。
- 指紋的期望值用 Python 依 Readify 的算法另外算出。
- 【未驗證】沒有和實際的 Readify App 對過；需要在裝置上確認（見報告）。
